# Makefile for edgefirst-camera - Software Process Automation
#
# This Makefile implements workflows from the Au-Zone Software Process Specification:
#   - Code formatting standards
#   - SBOM generation and license policy validation
#   - Pre-release quality checks and version verification
#
# Synchronized with SPS version: 2.0 (2025-11-24)

# ===========================================================================
# PROJECT CONFIGURATION
# ===========================================================================

PROJECT_TYPE := rust
SRC_DIRS := src tests crates
# The host tests CI's Quick tier runs (nextest-args in .github/workflows/ci.yml).
TEST_RUNNER ?= cargo nextest run
TEST_ARGS := --workspace --locked \
	--features edgefirst-camera/mock,edgefirst-camera/schemas,edgefirst-camera/file \
	--lib --bin edgefirst-camera \
	--test env_scrub --test on_target --test board --test publish --test subcommands \
	--test mock --test schema --test file --test v4l2_vivid --test layout
TEST_CMD := $(TEST_RUNNER) $(TEST_ARGS)
VERSION_FILE := Cargo.toml
VERSION_FILES := Cargo.toml CHANGELOG.md

# ===========================================================================
# STANDARD TARGETS
# ===========================================================================

.PHONY: help
help:
	@echo "Available targets:"
	@echo "  make format         - Format Rust code with cargo fmt"
	@echo "  make lint           - Run cargo clippy"
	@echo "  make test           - Run the workspace host tests CI runs (cargo nextest;"
	@echo "                        TEST_RUNNER=\"cargo test\" without nextest)"
	@echo "  make sbom           - Generate sbom/sbom.json and sbom/NOTICE and check the license policy"
	@echo "  make notice         - Rewrite NOTICE from sbom/sbom.json"
	@echo "  make abi-check      - Trace the vivid tests for V4L2 ioctl ABI mismatches"
	@echo "  make bench-capture  - Run the SDK capture benchmarks on a V4L2 camera"
	@echo "  make verify-version - Verify version consistency across files"
	@echo "  make pre-release    - Run all pre-release checks"
	@echo "  make clean          - Clean build artifacts"
	@echo ""
	@echo "Configuration:"
	@echo "  PROJECT_TYPE  = $(PROJECT_TYPE)"
	@echo "  SRC_DIRS      = $(SRC_DIRS)"
	@echo "  VERSION_FILE  = $(VERSION_FILE)"

# Format source code
.PHONY: format
format:
	@echo "Formatting Rust code..."
	@cargo fmt --all
	@echo "✓ Formatting complete"

# Lint code
.PHONY: lint
lint:
	@echo "Running clippy..."
	@cargo clippy --workspace --all-targets --all-features --locked -- -D warnings
	@echo "✓ Linting complete"

# Run tests
.PHONY: test
test:
	@echo "Running the workspace host tests..."
	@$(TEST_CMD)
	@echo "✓ Tests complete"

# Generate the SBOM with the organisation's scripts, at the commit ci.yml pins
.PHONY: sbom
sbom:
	@CI_SCRIPTS=$$(.github/scripts/fetch-ci-scripts.sh); \
		PROJECT_NAME=camera PROJECT_TYPE=application VERSION_FILE=Cargo.toml \
		SOURCE_DIRS="$(SRC_DIRS)" SBOM_MODE=$${SBOM_MODE:-dependency} \
		OUTPUT_DIR=sbom SCRIPT_DIR="$$CI_SCRIPTS" \
		"$$CI_SCRIPTS/generate_sbom.sh"

# Rewrite NOTICE's third-party list from the SBOM
.PHONY: notice
notice:
	@CI_SCRIPTS=$$(.github/scripts/fetch-ci-scripts.sh); \
		python3 "$$CI_SCRIPTS/generate_notice.py" sbom/sbom.json

# Verify version consistency
.PHONY: verify-version
verify-version:
	@echo "Verifying version consistency..."
	@echo "Extracting version from $(VERSION_FILE)..."
	@VERSION=$$(grep '^version' $(VERSION_FILE) | head -1 | sed 's/.*"\(.*\)".*/\1/'); \
	echo "Version found: $$VERSION"; \
	for file in $(VERSION_FILES); do \
		if [ -f "$$file" ]; then \
			if ! grep -q "$$VERSION" "$$file"; then \
				echo "✗ ERROR: Version $$VERSION not found in $$file"; \
				exit 1; \
			else \
				echo "  ✓ $$file contains $$VERSION"; \
			fi; \
		fi; \
	done
	@echo "✓ Version verification complete"

# Pre-release checklist
.PHONY: pre-release
pre-release: format lint test sbom verify-version
	@echo ""
	@echo "=================================================="
	@echo "Pre-Release Checklist Complete"
	@echo "=================================================="
	@echo "✓ Code formatting verified"
	@echo "✓ Linting passed"
	@echo "✓ Tests passed"
	@echo "✓ SBOM generated and validated"
	@echo "✓ Version consistency verified"
	@echo ""
	@VERSION=$$(grep '^version' $(VERSION_FILE) | head -1 | sed 's/.*"\(.*\)".*/\1/'); \
	echo "Next steps:"; \
	echo "  1. Commit on release/$$VERSION: git commit -s -m 'Release v$$VERSION'"; \
	echo "  2. Push and open the release pull request; release.yml builds every artifact"; \
	echo "  3. Merging it tags v$$VERSION, and publish.yml publishes the build"

# Clean build artifacts
.PHONY: clean
clean:
	@echo "Cleaning build artifacts..."
	@cargo clean
	@rm -f source-sbom*.json sbom.json deps-sbom.json
	@echo "✓ Clean complete"

# Additional Rust-specific targets
.PHONY: build
build:
	@echo "Building project..."
	@cargo build --release
	@echo "✓ Build complete"

.PHONY: doc
doc:
	@echo "Generating documentation..."
	@cargo doc --no-deps --open
	@echo "✓ Documentation complete"

.PHONY: bench
bench:
	@echo "Running benchmarks..."
	@cargo bench
	@echo "✓ Benchmarks complete"

.PHONY: bench-capture
bench-capture:
	@echo "Running the SDK capture benchmarks..."
	@cargo bench -p edgefirst-camera --bench capture
	@echo "✓ Capture benchmarks complete"

.PHONY: abi-check
abi-check:
	@echo "Checking V4L2 ioctls against the kernel ABI (needs vivid and strace)..."
	@bash .github/scripts/ioctl-abi-check.sh
	@echo "✓ ioctl ABI check passed"

.PHONY: coverage
coverage:
	@echo "Generating coverage report..."
	@cargo llvm-cov --all-features --workspace --html
	@echo "✓ Coverage report generated: target/llvm-cov/html/index.html"
