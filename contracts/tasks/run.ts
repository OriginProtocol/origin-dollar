#!/usr/bin/env tsx
/**
 * Standalone CLI entrypoint for Talos actions. The dispatcher spawns this as a
 * tsx/node child, e.g. `pnpm exec tsx tasks/run.ts harvest --network mainnet`.
 *
 * Usage: tsx tasks/run.ts <actionName> --network <net> [--flag value ...]
 */
import "dotenv/config";
import { readdirSync } from "node:fs";
import { join } from "node:path";
import { CHAIN_NAMES, initNetwork, setSigner } from "./lib/network";
import { getSigner } from "./lib/signer";
import { registry, type Logger } from "./lib/action";
import { coerceActionParams, parseCli } from "./lib/command";

function makeLog(name: string): Logger {
  const prefix = `[${name}]`;
  return {
    info: (msg, ...rest) => console.log(prefix, msg, ...rest),
    warn: (msg, ...rest) => console.warn(prefix, msg, ...rest),
    error: (msg, ...rest) => console.error(prefix, msg, ...rest),
  };
}

// Load every action file (side-effect: each self-registers into the registry).
async function loadActions(): Promise<void> {
  const actionsDir = join(__dirname, "actions");
  for (const file of readdirSync(actionsDir).sort()) {
    if (!file.endsWith(".ts") || file.startsWith("_")) continue;
    await import(join(actionsDir, file));
  }
}

function fail(msg: string, code = 2): never {
  console.error(msg);
  process.exit(code);
}

async function main(): Promise<void> {
  await loadActions();

  const { name, network, flags } = parseCli(process.argv.slice(2));
  if (!name) {
    fail(
      "usage: tsx tasks/run.ts <action> --network <net> [--flag value ...]\n" +
        `known actions: ${[...registry.keys()].sort().join(", ")}`
    );
  }
  const entry = registry.get(name);
  if (!entry) {
    fail(
      `Unknown action '${name}'. Known: ${[...registry.keys()]
        .sort()
        .join(", ")}`
    );
  }
  if (!network) fail("--network is required");

  const { chainId, networkName } = initNetwork(network);
  const log = makeLog(name);

  const { chains } = entry.config;
  if (chains && chains.length && !chains.includes(chainId)) {
    const valid = chains
      .map((id) => `${CHAIN_NAMES[id] ?? id} (${id})`)
      .join(", ");
    fail(`${name} only supports ${valid}, not ${networkName} (${chainId})`, 1);
  }

  let args: Record<string, unknown>;
  try {
    args = coerceActionParams(entry.params, flags);
  } catch (err) {
    fail((err as Error).message);
  }

  const signer = await getSigner();
  setSigner(signer);
  const start = Date.now();
  log.info(`Running on ${networkName} (${chainId})`);

  try {
    await entry.config.run({ signer, chainId, networkName, log, args });
    log.info(`Completed in ${((Date.now() - start) / 1000).toFixed(1)}s`);
  } catch (err) {
    const e = err as { name?: string; message?: string; stack?: string };
    log.error(`${e?.name ?? "Error"}: ${e?.message ?? String(err)}`);
    if (e?.stack) log.error(e.stack);
    process.exit(1);
  }
}

main().catch((err: Error) => fail(err.message));
