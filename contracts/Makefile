-include .env

.EXPORT_ALL_VARIABLES:
MAKEFLAGS += --no-print-directory

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                                 VARIABLES                                    ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

DEPLOY_SCRIPT   := scripts/deploy/DeployManager.s.sol
DEPLOY_BASE     := --account deployerKey --sender $(DEPLOYER_ADDRESS) --broadcast --slow
DEPLOY_BUILD    := contracts/ scripts/deploy/

# Rewrites deployments/<network>/<Name>.json for whatever the broadcast just
# deployed, so Talos crons and the standalone ops CLI keep resolving live
# addresses. Deliberately NOT wired into deploy-local: that target also
# broadcasts, but against a throwaway node.
#
# It runs even when `forge script` exits non-zero, with forge's exit code
# preserved afterwards. That matters because --verify runs AFTER the broadcast:
# a successful deploy whose Etherscan verification failed would otherwise skip
# the descriptor update and leave live crons pointing at the old contract — the
# exact silent drift this step exists to prevent. A descriptor failure still
# fails the target (`|| exit 1`); only forge's own exit code is deferred.
DESCRIPTORS     := node scripts/create-deployment-descriptors.js

# Clearing the chain's broadcast dir first is what makes "a run file exists"
# mean "this run deployed something". forge leaves the PREVIOUS run-latest.json
# byte-identical when a broadcast produces zero transactions, and `make
# deploy-local` broadcasts against `pnpm node:anvil` — which forks mainnet and
# so reports chain id 1. Without this, a local rehearsal followed by a
# no-op deploy-mainnet would replay anvil addresses into live descriptors.
CLEAR_BROADCAST := rm -rf broadcast/DeployManager.s.sol

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                                 COMPILERS                                    ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# Build, test and coverage run on Solar (a full build takes a few seconds). Anything that deploys or
# simulates a deployment runs on solc: that is the bytecode that goes on-chain and gets verified. Gas reports
# and snapshots run on solc too, so that their numbers describe that bytecode.
SOLAR           := solar:0.3.1
SOLC            := 0.8.28

# Foundry release used by `make install` and by CI. CI reads FOUNDRY, SOLAR and SOLC from this file
# (.github/actions/setup), so bump them here. SOLC is also pinned as `solc_version` in foundry.toml, which
# bare forge commands use, including `forge inspect` in the deploy-time storage check: bump both together.
FOUNDRY         := v1.10.1

# Fail fast if the two solc pins drift apart (the storage check would then build with another compiler).
FOUNDRY_TOML_SOLC := $(shell sed -nE 's/^solc_version[[:space:]]*=[[:space:]]*"([^"]*)".*/\1/p' $(dir $(lastword $(MAKEFILE_LIST)))foundry.toml)
ifneq ($(SOLC),$(FOUNDRY_TOML_SOLC))
$(error SOLC is "$(SOLC)" in Makefile but solc_version is "$(FOUNDRY_TOML_SOLC)" in foundry.toml: set both to the same version)
endif

# FOUNDRY_SOLC / DAPP_SOLC from the shell or .env override `--use`, so never pass them to forge.
unexport FOUNDRY_SOLC FOUNDRY_SOLC_VERSION DAPP_SOLC DAPP_SOLC_VERSION

# out/ and cache/ are shared by both compilers, and forge reuses artifacts built by the other one.
# OUT_COMPILERS lists the compilers that built out/, named like `--use` ("0.8.28", "solar:0.3.1").
OUT_COMPILERS   = grep -rhoE --include='*.json' '[0-9]+\.[0-9]+\.[0-9]+\+commit\.[0-9a-f]+(\.solar\.[0-9]+\.[0-9]+\.[0-9]+)?' out 2>/dev/null \
                  | sed -E 's/.*\.solar\./solar:/; s/\+commit\..*//' | sort -u

# Wipe out/ and cache/ if they hold artifacts from any compiler other than $(1).
define fresh-out
	@if $(OUT_COMPILERS) | grep -qvxF '$(1)'; then \
		echo "out/ holds artifacts from another compiler than $(1): removing out/ and cache/"; \
		rm -rf out cache; \
	fi
endef

# Deployments: always start from scratch, build with solc, and refuse to go on if out/ holds anything else.
define build-solc
	rm -rf out cache
	forge build --use $(SOLC) $(DEPLOY_BUILD)
	@found="$$($(OUT_COMPILERS))"; if [ "$$found" != "$(SOLC)" ]; then \
		echo "ERROR: out/ must be built by solc $(SOLC) only, found: $$found"; exit 1; \
	fi
endef

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                                  DEFAULT                                     ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

default:
	forge fmt scripts/ tests/
	$(MAKE) build

install:
	foundryup --install $(FOUNDRY)
	forge soldeer install
	./install-deps.sh
	pnpm i

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                                   CLEAN                                      ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

clean:
	rm -rf broadcast cache out
	find build -name '*fork*' -delete 2>/dev/null || true
	rm -f deployments-fork-*.json

clean-all: clean
	rm -rf dependencies node_modules soldeer.lock lcov.info coverage

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                                    Build                                     ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# Build everything: make build
build:
	$(call fresh-out,$(SOLAR))
	forge build --use $(SOLAR)

# Prefer targeted builds while iterating: compiling only the subtree you need
# can reduce compilation time significantly by avoiding unrelated sources.
# Build a specific subtree by converting "-" in the target suffix to "/".
# Examples:
#   make build-contracts   -> forge build contracts/
#   make build-tests       -> forge build tests/
#   make build-tests-unit  -> forge build tests/unit/
#   make build-tests-fork  -> forge build tests/fork/
#   make build-tests-smoke -> forge build tests/smoke/
#   make build-scripts     -> forge build scripts/
build-%:
	$(call fresh-out,$(SOLAR))
	forge build --use $(SOLAR) $(subst -,/,$*)/

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                                   TESTS                                      ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# Base test command
test-base:
	$(call fresh-out,$(SOLAR))
	forge test --use $(SOLAR) --summary -vvv

# Run all tests
test:
	$(MAKE) test-base

# Run tests matching a function name: make test-f-testSwap
test-f-%:
	FOUNDRY_MATCH_TEST=$* $(MAKE) test-base

# Run tests matching a contract name: make test-c-OETHVault
test-c-%:
	FOUNDRY_MATCH_CONTRACT=$* $(MAKE) test-base

# Run tests by category
# Examples:
#   make test-unit               -> run all unit tests
#   make test-fork               -> run all fork tests
#   make test-fork-mainnet       -> run fork tests for mainnet
#   make test-smoke              -> run all smoke tests
#   make test-smoke-base         -> run smoke tests for base
test-unit:
	$(call fresh-out,$(SOLAR))
	forge build --use $(SOLAR) contracts/ tests/unit/ tests/mocks/
	FOUNDRY_MATCH_PATH='tests/unit/**' $(MAKE) test-base

test-fork:
	$(call fresh-out,$(SOLAR))
	forge build --use $(SOLAR) contracts/ tests/fork/ tests/mocks/
	FOUNDRY_MATCH_PATH='tests/fork/**' $(MAKE) test-base

test-fork-%:
	$(call fresh-out,$(SOLAR))
	forge build --use $(SOLAR) contracts/ tests/fork/$*/ tests/mocks/
	FOUNDRY_MATCH_PATH='tests/fork/$*/**' $(MAKE) test-base

test-smoke:
	$(call fresh-out,$(SOLAR))
	forge build --use $(SOLAR) contracts/ tests/smoke/ scripts/ tests/mocks/
	FOUNDRY_MATCH_PATH='tests/smoke/**' $(MAKE) test-base

test-smoke-%:
	$(call fresh-out,$(SOLAR))
	forge build --use $(SOLAR) contracts/ tests/smoke/$*/ scripts/ tests/mocks/
	FOUNDRY_MATCH_PATH='tests/smoke/$*/**' $(MAKE) test-base

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                                 COVERAGE                                     ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

coverage:
	$(call fresh-out,$(SOLAR))
	forge coverage --use $(SOLAR) --report lcov

coverage-html: coverage
	genhtml ./lcov.info -o coverage --branch-coverage

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                                   GAS                                        ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# Gas numbers must describe the bytecode that gets deployed, so these run on solc, not Solar. They build
# everything first: the smoke tests load the deploy scripts from out/, and `forge test` does not compile them.
gas:
	$(call fresh-out,$(SOLC))
	forge build --use $(SOLC)
	forge test --use $(SOLC) --gas-report

snapshot:
	$(call fresh-out,$(SOLC))
	forge build --use $(SOLC)
	forge snapshot --use $(SOLC)

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                                  DEPLOY                                      ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# Examples:
#   make deploy-mainnet          -> deploy to mainnet with verification
#   make deploy-base             -> deploy to base with verification
#   make deploy-local            -> deploy to local node (no verification)
deploy-mainnet:
	$(build-solc)
	$(CLEAR_BROADCAST)/1
	@forge script $(DEPLOY_SCRIPT) --use $(SOLC) --rpc-url $(MAINNET_PROVIDER_URL) $(DEPLOY_BASE) --verify -vvvv; rc=$$?; $(DESCRIPTORS) --chain-id 1 || exit 1; exit $$rc

deploy-base:
	$(build-solc)
	$(CLEAR_BROADCAST)/8453
	@forge script $(DEPLOY_SCRIPT) --use $(SOLC) --rpc-url $(BASE_PROVIDER_URL) $(DEPLOY_BASE) --verify -vvvv; rc=$$?; $(DESCRIPTORS) --chain-id 8453 || exit 1; exit $$rc

deploy-hyperevm:
	$(build-solc)
	$(CLEAR_BROADCAST)/999
	@forge script $(DEPLOY_SCRIPT) --use $(SOLC) --rpc-url $(HYPEREVM_PROVIDER_URL) $(DEPLOY_BASE) --verify -vvvv; rc=$$?; $(DESCRIPTORS) --chain-id 999 || exit 1; exit $$rc

deploy-hoodi:
	$(build-solc)
	$(CLEAR_BROADCAST)/560048
	@forge script $(DEPLOY_SCRIPT) --use $(SOLC) --rpc-url $(HOODI_PROVIDER_URL) $(DEPLOY_BASE) --verify -vvvv; rc=$$?; $(DESCRIPTORS) --chain-id 560048 || exit 1; exit $$rc

deploy-local:
	$(build-solc)
	@forge script $(DEPLOY_SCRIPT) --use $(SOLC) --rpc-url $(LOCAL_URL) $(DEPLOY_BASE) -vvvv

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                                 SIMULATE                                     ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# Simulate deployment without broadcasting
# Examples:
#   make simulate                -> simulate on mainnet (default)
#   make simulate NETWORK=base   -> simulate on base
NETWORK ?= mainnet
RPC_URL = $(if $(filter hoodi,$(NETWORK)),$(HOODI_PROVIDER_URL),$(if $(filter base,$(NETWORK)),$(BASE_PROVIDER_URL),$(if $(filter hyperevm,$(NETWORK)),$(HYPEREVM_PROVIDER_URL),$(MAINNET_PROVIDER_URL))))

simulate:
	$(build-solc)
	@forge script $(DEPLOY_SCRIPT) --use $(SOLC) --fork-url $(RPC_URL) -vvvv

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                            UPDATE DEPLOYMENTS                                ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# TODO: Not ready yet — needs UpdateGovernanceMetadata.s.sol script
# update-deployments:
# 	forge build
# 	@forge script scripts/automation/UpdateGovernanceMetadata.s.sol --fork-url $(MAINNET_PROVIDER_URL) -vvvv

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                                  VERIFY                                      ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# Compare local contract with deployed bytecode
# Usage: make match file=contracts/vault/VaultCore.sol addr=0xCED...
SHELL := /bin/bash
match:
	@if [ -z "$(file)" ] || [ -z "$(addr)" ]; then \
		echo "Usage: make match file=<path> addr=<address>"; \
		exit 1; \
	fi
	@name=$$(basename $(file) .sol); \
	diff <(forge flatten $(file)) <(cast source --flatten $(addr)) \
	&& printf "✅ Success: Local contract %-20s matches deployment at $(addr)\n" "$$name" \
	|| printf "❌ Failure: Local contract %-20s differs from deployment at $(addr)\n" "$$name"

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                                  UTILS                                       ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# Update Foundry fork block numbers in .env to latest - 20 blocks.
update-fork-blocks:
	@set -euo pipefail; \
	mainnet_block=$$(( $$(cast block-number --rpc-url "$$MAINNET_PROVIDER_URL") - 20 )); \
	base_block=$$(( $$(cast block-number --rpc-url "$$BASE_PROVIDER_URL") - 20 )); \
	arbitrum_block=$$(( $$(cast block-number --rpc-url "$$ARBITRUM_PROVIDER_URL") - 20 )); \
	awk \
		-v mainnet="$$mainnet_block" \
		-v base="$$base_block" \
		-v arbitrum="$$arbitrum_block" \
		'BEGIN { \
			values["FORK_BLOCK_NUMBER_MAINNET"] = mainnet; \
			values["FORK_BLOCK_NUMBER_BASE"] = base; \
			values["FORK_BLOCK_NUMBER_ARBITRUM"] = arbitrum; \
		} \
		/^(FORK_BLOCK_NUMBER_MAINNET|FORK_BLOCK_NUMBER_BASE|FORK_BLOCK_NUMBER_ARBITRUM)=/ { \
			key = $$0; sub(/=.*/, "", key); \
			if (!seen[key]++) print key "=" values[key]; \
			next; \
		} \
		{ print } \
		END { \
			if (!seen["FORK_BLOCK_NUMBER_MAINNET"]) print "FORK_BLOCK_NUMBER_MAINNET=" mainnet; \
			if (!seen["FORK_BLOCK_NUMBER_BASE"]) print "FORK_BLOCK_NUMBER_BASE=" base; \
			if (!seen["FORK_BLOCK_NUMBER_ARBITRUM"]) print "FORK_BLOCK_NUMBER_ARBITRUM=" arbitrum; \
		}' .env > .env.tmp; \
	mv .env.tmp .env; \
	printf 'Updated fork blocks (latest - 20):\n  mainnet: %s\n  base: %s\n  arbitrum: %s\n' \
		"$$mainnet_block" "$$base_block" "$$arbitrum_block"

# Print a frame with centered text: make frame text="SECTION NAME"
frame:
	@if [ -z "$(text)" ]; then echo "Usage: make frame text=\"SECTION NAME\""; exit 1; fi
	@awk -v t="$(text)" 'BEGIN { \
		w=78; \
		printf "// ╔"; for(i=0;i<w;i++) printf "═"; print "╗"; \
		pad=int((w-length(t))/2); \
		printf "// ║"; for(i=0;i<pad;i++) printf " "; printf "%s", t; \
		for(i=0;i<w-pad-length(t);i++) printf " "; print "║"; \
		printf "// ╚"; for(i=0;i<w;i++) printf "═"; print "╝"; \
	}'

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                                   LINT                                       ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# forge lint over scripts/ and tests/ (CI runs it):
#   unused-import                     imports that nothing uses
#   environment-read-across-mutation  block.timestamp / block.number read again after vm.warp / vm.roll.
#                                     Solar serves the earlier value there: read the clock with
#                                     vm.getBlockTimestamp() / vm.getBlockNumber() instead.
lint-forge:
	forge lint --only-lint unused-import --only-lint environment-read-across-mutation -D notes -- scripts/ tests/

lint-imports: lint-forge

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                                  PHONY                                       ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

.PHONY: test test-base test-unit test-fork test-fork-% test-smoke test-smoke-% \
        coverage coverage-html gas snapshot build build-% \
        deploy-mainnet deploy-base deploy-hyperevm deploy-hoodi deploy-local simulate \
        match clean clean-all install update-fork-blocks frame lint-forge lint-imports
