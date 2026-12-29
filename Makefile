# Every target runs inside the test toolbox image (tests/toolbox/Dockerfile),
# so the host only needs Docker and make. Inside the toolbox (IN_TOOLBOX=1)
# the commands run directly.
TOOLBOX := nfs-ganesha-addon-toolbox

ifeq ($(IN_TOOLBOX),1)
RUN :=
RUN_PRIV :=
else
# Repo is mounted at the same path so nested `docker run -v` paths resolve on the host.
RUN = docker run --rm -v "$(CURDIR):$(CURDIR)" -w "$(CURDIR)" \
	--user "$$(id -u):$$(id -g)" $(TOOLBOX)
# Functional tests mount NFS and drive the host's Docker, so they run as root,
# privileged, on the host network. They see host PIDs so they can inspect the
# add-on's processes from outside (docker exec would run under its AppArmor profile).
# IMAGE and SKIP_BUILD (when set) make it test a given image, e.g. the exact
# image the publish workflow is about to push. CI (set on GitHub's runners)
# turns a skip for a missing kernel driver into a failure.
RUN_PRIV = docker run --rm -v "$(CURDIR):$(CURDIR)" -w "$(CURDIR)" \
	--privileged --network host --pid host -v /var/run/docker.sock:/var/run/docker.sock \
	-e IMAGE -e SKIP_BUILD -e CI $(TOOLBOX)
endif

.PHONY: toolbox lint unit functional test clean

toolbox:
ifneq ($(IN_TOOLBOX),1)
	docker build -q -t $(TOOLBOX) tests/toolbox > /dev/null
endif

lint: toolbox
	$(RUN) shellcheck nfs-ganesha/*.sh $(wildcard scripts/*.sh tests/functional/*.bash tests/haos/*.sh)
	$(RUN) hadolint --config .hadolint.yaml nfs-ganesha/Dockerfile tests/toolbox/Dockerfile tests/haos/Dockerfile
	$(RUN) yamllint .
	$(RUN) scripts/check-version.sh

unit: toolbox
	$(RUN) bats tests/unit

# with-ntfs3.sh offers to load the driver the NTFS test needs, if this machine
# doesn't load it by itself.
functional: toolbox
	scripts/with-ntfs3.sh $(RUN_PRIV) bats tests/functional

test: lint unit functional

# Functional tests run as root; remove anything an interrupted run left behind.
clean: toolbox
	-docker rm -f nfs-ganesha-functional > /dev/null 2>&1
	-docker rm -f nfs-ganesha-functional-src > /dev/null 2>&1
	-docker volume rm nfs-ganesha-functional-drive nfs-ganesha-functional-nfs > /dev/null 2>&1
	-[ ! -f .test-work/drive.dev ] || docker run --rm --privileged -v /dev:/dev $(TOOLBOX) \
		losetup -d "$$(cat .test-work/drive.dev)"
	$(RUN_PRIV) rm -rf .test-work .test-logs
	-$(RUN_PRIV) sh -c '[ -d /sys/kernel/security/apparmor ] || mount -t securityfs securityfs /sys/kernel/security; \
		printf nfs_ganesha_test > /sys/kernel/security/apparmor/.remove' 2>/dev/null
