GOLANG_CROSS_VERSION  ?= v1.26.10

# Check if the 'plugin' variable is set
validate_plugin:
ifndef plugin
	$(error "The 'plugin' variable is missing. Usage: make build plugin=<plugin_name> [plugin_version=<version>] [plugin_github_url=<url>]")
endif

# Check if plugin_github_url is provided when plugin_version is specified
validate_version:
ifdef plugin_version
ifndef plugin_github_url
	$(error "The 'plugin_github_url' variable is required when 'plugin_version' is specified")
endif
endif

build: validate_plugin validate_version

	# Remove existing work dir and create a new directory for the render process
	rm -rf work && \
	mkdir -p work

	# Copy the entire source tree, excluding .git directory, into the new directory
	# (tar rather than rsync, which the goreleaser-cross image doesn't have)
	tar -cf - --exclude=./.git --exclude=./work . | tar -xf - -C work

	# Change to the new directory to perform operations. The generator runs on
	# the build host, so it's built for the host even when GOOS/GOARCH are set
	# for a cross build (e.g. GOOS=darwin on Linux).
	cd work && \
	GOOS=$$(go env GOHOSTOS) GOARCH=$$(go env GOHOSTARCH) go run generate/generator.go templates . $(plugin) $(plugin_version) $(plugin_github_url) && \
	if [ ! -z "$(plugin_version)" ]; then \
		MAJOR_VERSION=$$(echo $(plugin_version) | grep -o '^v[0-9]\+' || echo "v1") && \
		if [ "$$MAJOR_VERSION" = "v1" ] || [ "$$MAJOR_VERSION" = "v0" ]; then \
			echo "go get $(plugin_github_url)@$(plugin_version)" && \
			go get $(plugin_github_url)@$(plugin_version); \
		else \
			echo "go get $(plugin_github_url)/$$MAJOR_VERSION@$(plugin_version)" && \
			go get $(plugin_github_url)/$$MAJOR_VERSION@$(plugin_version); \
		fi; \
	fi && \
	go mod tidy && \
	if [ -f replace.mod ]; then \
		cat replace.mod >> go.mod && \
		go mod tidy; \
	fi && \
	$(MAKE) -f out/Makefile build

	# Copy the created binary from the work directory
	cp work/steampipe_sqlite_$(plugin).so .

	# Note: The work directory will contain the full code tree with changes, 
	# binaries will be copied to the actual root directory.

# render target
render: validate_plugin validate_version
	@echo "Rendering code for plugin: $(plugin)"

	# Remove existing work dir and create a new directory for the render process
	rm -rf work && \
	mkdir -p work

	# Copy the entire source tree, excluding .git directory, into the new directory
	# (tar rather than rsync, which the goreleaser-cross image doesn't have)
	tar -cf - --exclude=./.git --exclude=./work . | tar -xf - -C work

	# Change to the new directory to perform operations. The generator is built
	# for the host, as in the build target.
	cd work && \
	GOOS=$$(go env GOHOSTOS) GOARCH=$$(go env GOHOSTARCH) go run generate/generator.go templates . $(plugin) $(plugin_version) $(plugin_github_url) && \
	if [ ! -z "$(plugin_version)" ]; then \
		echo "go get $(plugin_github_url)@$(plugin_version)" && \
		go get $(plugin_github_url)@$(plugin_version); \
	fi && \
	go mod tidy && \
	if [ -f replace.mod ]; then \
		cat replace.mod >> go.mod && \
		go mod tidy; \
	fi

	# Note: The work directory will contain the full code tree with rendered changes

# build_from_work target
build_from_work: validate_plugin validate_version
	@if [ ! -d "work" ]; then \
		echo "Error: 'work' directory does not exist. Please run the render target first." >&2; \
		exit 1; \
	fi
	@echo "Building from work directory for plugin: $(plugin)"

	# Change to the work directory to perform build operations
	cd work && \
	$(MAKE) -f out/Makefile build

	# Copy the created binary from the work directory
	cp work/steampipe_sqlite_$(plugin).so .

	# Note: This target builds from the 'work' directory and binaries will be copied to the actual root directory.

clean:
	rm -rf work

.PHONY: release-dry-run
release-dry-run:
	@docker run \
		--rm \
		-e CGO_ENABLED=1 \
		-v /var/run/docker.sock:/var/run/docker.sock \
		-v `pwd`:/go/src/steampipe-sqlite \
		-w /go/src/steampipe-sqlite \
		ghcr.io/goreleaser/goreleaser-cross:${GOLANG_CROSS_VERSION} \
		--clean --skip=validate --skip=publish --snapshot
