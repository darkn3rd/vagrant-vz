NAME := vagrant-vz
VERSION := $(shell sed -n 's/.*VERSION = "\(.*\)".*/\1/p' lib/vagrant-vz/version.rb)
TAG := v$(VERSION)
GEM := pkg/$(NAME)-$(VERSION).gem
SOURCES := $(NAME).gemspec README.md LICENSE $(shell find lib locales -type f)

.PHONY: help version test smoke-libvirt smoke-raw build install uninstall doctor clean \
	check-release publish tag github-release release

help:
	@echo "make test            run the unit tests"
	@echo "make smoke-libvirt   boot a libvirt box (qcow2 disk) with the installed plugin"
	@echo "make smoke-raw       boot a native vz box (raw disk) with the installed plugin"
	@echo "make build           build $(GEM)"
	@echo "make install         build, then install it into Vagrant"
	@echo "make uninstall       remove the plugin from Vagrant"
	@echo "make doctor          check that this Mac can run the provider"
	@echo "make clean           delete pkg/"
	@echo "make check-release   check that $(VERSION) can be released"
	@echo "make publish         push $(GEM) to RubyGems"
	@echo "make tag             create and push the $(TAG) tag"
	@echo "make github-release  create the $(TAG) GitHub release with the gem"
	@echo "make release         check-release, test, publish, tag, github-release"

version:
	@echo $(VERSION)

test:
	ruby -Ilib -Itest -e 'Dir["test/*_test.rb"].each { |f| require_relative f }'

# These boot real VMs with the plugin that is installed, so run `make install`
# first, and run them from a terminal app allowed under Local Network in
# System Settings (see scripts/smoke).
smoke-libvirt:
	@scripts/smoke libvirt

smoke-raw:
	@scripts/smoke raw

build: $(GEM)

$(GEM): $(SOURCES)
	mkdir -p pkg
	gem build $(NAME).gemspec --output $@

install: $(GEM)
	vagrant plugin install $(GEM)

uninstall:
	vagrant plugin uninstall $(NAME)

doctor:
	@scripts/doctor

clean:
	rm -rf pkg

# A release must come from a clean, pushed tree, and its version must
# not be on RubyGems or tagged yet: a pushed gem version can't be
# replaced, only yanked.
check-release:
	@test -n "$(VERSION)" || { echo "no VERSION in lib/vagrant-vz/version.rb"; exit 1; }
	@test -z "$$(git status --porcelain)" || { echo "uncommitted or untracked files; commit them first"; exit 1; }
	@git fetch --quiet origin
	@test -z "$$(git log --oneline @{upstream}..HEAD 2>/dev/null)" || \
		{ echo "unpushed commits; push them first"; exit 1; }
	@! git rev-parse --quiet --verify "refs/tags/$(TAG)" >/dev/null || \
		{ echo "tag $(TAG) already exists; bump the version"; exit 1; }
	@code=$$(curl -s -o /dev/null -w '%{http_code}' \
		https://rubygems.org/api/v2/rubygems/$(NAME)/versions/$(VERSION).json); \
		test "$$code" = 404 || { echo "$(NAME) $(VERSION) is already on RubyGems; bump the version"; exit 1; }
	@echo "$(NAME) $(VERSION) can be released from $$(git branch --show-current) at $$(git rev-parse --short HEAD)"

# gem push asks for an MFA code from your authenticator app
publish: $(GEM)
	gem push $(GEM)

tag:
	git tag -a $(TAG) -m "$(NAME) $(VERSION)"
	git push origin $(TAG)

github-release: $(GEM)
	gh release create $(TAG) $(GEM) --title $(TAG) --generate-notes --verify-tag

release: check-release test
	$(MAKE) publish
	$(MAKE) tag
	$(MAKE) github-release
