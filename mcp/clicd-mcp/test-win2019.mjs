import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const transport = new StdioClientTransport({
  command: process.execPath,
  args: [join(here, "server.js")],
  cwd: here,
  env: { ...process.env },
});
const client = new Client({ name: "clicd-win2019-test", version: "1.0.0" });
await client.connect(transport);

const { tools } = await client.listTools();
console.log("TOOLS:", tools.map((t) => t.name).join(", "));

const name = process.argv[2] || "w2019-mcp1";
console.log(`--- clicd_win2019_create ${name} ---`);
const res = await client.callTool(
  { name: "clicd_win2019_create", arguments: { name, vcpu: 2, ram_mb: 2048, disk_gb: 30 } },
  undefined,
  { timeout: 900000 }
);
console.log(JSON.stringify(res, null, 2).slice(0, 2000));

await client.close();
