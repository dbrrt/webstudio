/** Talks to the real server: HTTP/1.1 for files, and gRPC over HTTP/2 and HTTP/3. */
import { afterAll, beforeAll, expect, test } from "bun:test";
import { mkdtemp, readdir, rm } from "node:fs/promises";
import { connect as connectTcp } from "node:net";
import { connect, type ClientHttp2Session } from "node:http2";
import { tmpdir } from "node:os";
import { join, relative } from "node:path";
import { Server } from "../browser/chrome.ts";

const root = join(import.meta.dir, "../..");
const dist = join(root, "dist");
const curlHasQuic = (await Bun.$`curl --version`.nothrow().quiet().text()).includes("HTTP3");
const server = new Server();
let dir = "";
let h2: ClientHttp2Session;

type Field = [number, string | Uint8Array | number | bigint];
type Reply = { status: string; message: string; id: number; size: number; data: Buffer };

function varint(v: bigint): number[] {
  const out: number[] = [];
  for (; v > 127n; v >>= 7n) out.push(Number(v & 127n) | 128);
  return [...out, Number(v)];
}
/** Encodes integers, text and bytes, inside the five-byte gRPC prefix. */
function request(fields: Field[]): Buffer {
  const body = Buffer.concat(fields.flatMap(([n, v]) => {
    if (typeof v === "number" || typeof v === "bigint") return [Buffer.from([...varint(BigInt(n << 3)), ...varint(BigInt(v))])];
    const b = Buffer.from(v as string);
    return [Buffer.from([...varint(BigInt((n << 3) | 2)), ...varint(BigInt(b.length))]), b];
  }));
  const head = Buffer.alloc(5);
  head.writeUInt32BE(body.length, 1);
  return Buffer.concat([head, body]);
}
function result(framed: Buffer): Pick<Reply, "id" | "size" | "data"> {
  const r = { id: 0, size: 0, data: Buffer.alloc(0) as Buffer };
  const b = framed.subarray(5);
  let i = 0;
  const next = () => {
    let v = 0;
    for (let s = 1; ; s *= 128) {
      const c = b[i++]!;
      v += (c & 127) * s;
      if (c < 128) return v;
    }
  };
  while (i < b.length) {
    const tag = next();
    const v = next();
    if (tag === 8) r.id = v;
    else if (tag === 16) r.size = v;
    else if (tag === 26) r.data = b.subarray(i, (i += v));
    else throw new Error(`Unexpected field ${tag}`);
  }
  return r;
}

type Call = (method: string, fields?: Field[]) => Promise<Reply>;

const overHttp2: Call = (method, fields = []) =>
  new Promise((ok, no) => {
    const s = h2.request({ ":method": "POST", ":path": `/webstudio.v1.Engine/${method}`, "content-type": "application/grpc", te: "trailers" });
    const parts: Buffer[] = [];
    let trailers: any = {};
    s.on("data", (d) => parts.push(Buffer.from(d)));
    s.on("trailers", (t) => (trailers = t));
    s.on("error", no);
    s.on("end", () => ok({ status: String(trailers["grpc-status"]), message: trailers["grpc-message"] ?? "", ...result(Buffer.concat(parts)) }));
    s.end(request(fields));
  });

/** Uses Bolt's own client: Bolt does not complete a handshake with others yet. */
const overHttp3: Call = async (method, fields = []) => {
  const p = Bun.spawn([join(root, "zig-out/bin/quic-client"), String(server.port), `/webstudio.v1.Engine/${method}`], { stdin: request(fields), stderr: "pipe" });
  const [out, err, code] = await Promise.all([new Response(p.stdout).arrayBuffer(), new Response(p.stderr).text(), p.exited]);
  if (code) throw new Error(err);
  const all = Buffer.from(out);
  const end = all.indexOf(10);
  const [, status, message] = all.toString("latin1", 0, end).match(/^(\S+) (.*)$/)!;
  return { status: status!, message: message!, ...result(all.subarray(end + 1)) };
};

/** Follows a result to its end. */
async function all(call: Call, method: string, fields: Field[] = []): Promise<Buffer> {
  const first = await call(method, fields);
  expect([first.status, first.message]).toEqual(["0", ""]);
  const parts = [first.data];
  for (let at = first.data.length; at < first.size; ) {
    const r = await call("Read", [[1, first.id], [2, at]]);
    expect([r.status, r.size]).toEqual(["0", first.size]);
    expect(r.data.length).toBeGreaterThan(0);
    parts.push(r.data);
    at += r.data.length;
  }
  return Buffer.concat(parts);
}
const json = async (...a: Parameters<typeof all>) => JSON.parse((await all(...a)).toString());
const command = (name: string, params: object = {}): Field[] => [[1, JSON.stringify({ name, params })]];

/** Random pixels, which do not compress. */
function noise(width: number, height: number): Uint8Array {
  const px = new Uint8Array(width * height * 4);
  for (let i = 0; i < px.length; i += 65536) crypto.getRandomValues(px.subarray(i, i + 65536));
  return px;
}

beforeAll(async () => {
  dir = await mkdtemp(join(tmpdir(), "webstudio-server-"));
  await Bun.$`openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 2 -subj /CN=localhost -addext subjectAltName=DNS:localhost -keyout ${dir}/key.pem -out ${dir}/cert.pem`.quiet();
  await server.start([join(dir, "cert.pem"), join(dir, "key.pem")]);
  h2 = connect(server.url);
});
afterAll(async () => {
  h2?.close();
  await server.stop();
  await rm(dir, { recursive: true, force: true });
});

test("every built file arrives whole, with its type and security headers", async () => {
  for (const f of await readdir(dist, { recursive: true, withFileTypes: true })) {
    if (!f.isFile()) continue;
    const name = relative(dist, join(f.parentPath, f.name));
    const r = await fetch(server.url + name);
    expect(r.status).toBe(200);
    expect(r.headers.get("content-security-policy")).toContain("default-src 'none'");
    expect(r.headers.get("x-content-type-options")).toBe("nosniff");
    expect(Buffer.from(await r.arrayBuffer()).equals(Buffer.from(await Bun.file(join(dist, name)).bytes()))).toBe(true);
  }
  expect((await fetch(server.url + "engine.wasm")).headers.get("content-type")).toBe("application/wasm");
  expect((await fetch(server.url + "fonts/LiberationSans-Bold.ttf")).headers.get("content-type")).toBe("font/ttf");
  expect((await fetch(server.url + "?x=1")).headers.get("content-type")).toBe("text/html; charset=utf-8");
  expect((await fetch(server.url + "missing.js")).status).toBe(404);
  for (const path of ["layers/", "layers", "paths/", "paths", "sound/", "sound"]) {
    const r = await fetch(server.url + path);
    expect(r.status).toBe(200);
    expect(r.headers.get("content-type")).toBe("text/html; charset=utf-8");
    expect(await r.text()).toContain(path.startsWith("layers") ? "PhotoFool" : path.startsWith("paths") ? "VectorFool" : "SoundFool");
  }
  for (const path of ["docs", "docs/", "docs/photofool/", "docs/vectorfool/", "docs/soundfool/", "docs/process/"]) {
    const r = await fetch(server.url + path);
    expect(r.status).toBe(200);
    expect(r.headers.get("content-type")).toBe("text/html; charset=utf-8");
  }
  const head = await fetch(server.url + "engine.wasm", { method: "HEAD" });
  expect(Number(head.headers.get("content-length"))).toBe(Bun.file(join(dist, "engine.wasm")).size);
});

test("a client that reads slowly still gets the whole file", async () => {
  const size = Bun.file(join(dist, "engine.wasm")).size;
  let got = 0;
  await new Promise<void>((ok, no) => {
    const s = connectTcp(server.port, "127.0.0.1", () => s.write("GET /engine.wasm HTTP/1.1\r\nhost: localhost\r\nconnection: close\r\n\r\n"));
    s.on("data", (d) => {
      got += d.length;
      s.pause();
      setTimeout(() => s.resume(), 5);
    });
    s.on("error", no);
    s.on("close", () => ok());
  });
  expect(got).toBeGreaterThan(size);
});

test("a web page cannot reach the API with HTTP/1.1", async () => {
  const r = await fetch(`${server.url}webstudio.v1.Engine/State`, { method: "POST", headers: { "content-type": "application/grpc" }, body: new Uint8Array(request([])) });
  expect(r.status).toBe(415);
});

for (const [name, call] of [["HTTP/2", overHttp2], ["HTTP/3", overHttp3]] as const)
  test(`gRPC over ${name}: edit and export`, async () => {
    const list = await json(call, "Commands");
    expect(list.some((c: any) => c.name === "document.create")).toBe(true);
    const made = await json(call, "Command", command("document.create", { width: 60, height: 40, background: [10, 20, 30], name }));
    expect([made.active.width, made.active.height]).toEqual([60, 40]);
    expect((await json(call, "AddImage", [[1, "Dot"], [2, 2], [3, 2], [4, new Uint8Array(16).fill(200)]])).active.layers.length).toBe(2);
    const undone = await json(call, "Command", command("history.undo"));
    expect(undone.active.layers.length).toBe(1);
    const png = await all(call, "ExportPng");
    expect([png.toString("latin1", 1, 4), png.readUInt32BE(16), png.readUInt32BE(20)]).toEqual(["PNG", 60, 40]);

    const wrong = await call("Command", command("no.such"));
    expect([wrong.status, wrong.message]).toEqual(["3", "This command does not exist."]);
    expect((await call("Nothing")).status).toBe("12");
    const old = await call("State");
    await call("State");
    expect((await call("Read", [[1, old.id], [2, 0]])).status).toBe("10");
    await call("Command", command("document.close", { id: undone.active.id }));
  }, 30000);

// Bolt accepts only clients whose connection IDs are 8 bytes long. When this starts to pass, Bolt has
// been fixed: use curl in `overHttp3`, and update the contract.
(curlHasQuic ? test.failing : test.skip)("curl can call the API over HTTP/3", async () => {
  await Bun.write(join(dir, "request"), request([]));
  const r = await Bun.$`curl --http3-only -sS --max-time 2 --cacert ${dir}/cert.pem -H ${"content-type: application/grpc"} --data-binary @${dir}/request -o /dev/null -w ${"%{http_code}"} --resolve localhost:${server.port}:127.0.0.1 https://localhost:${server.port}/webstudio.v1.Engine/State`.nothrow().quiet();
  expect(r.stdout.toString()).toBe("200");
});

test("large images go in and come out over HTTP/2 unchanged", async () => {
  const px = noise(700, 600);
  const added = await json(overHttp2, "AddImage", [[1, "Noise"], [2, 700], [3, 600], [4, px], [5, 1]]);
  expect(added.active.width).toBe(700);
  const png = await all(overHttp2, "ExportPng");
  expect(png.length).toBeGreaterThan(1_600_000);
  const saved = await all(overHttp2, "Save");
  expect((await json(overHttp2, "Open", [[1, "Again"], [2, saved]])).warnings).toEqual([]);
  expect((await all(overHttp2, "ExportPng")).equals(png)).toBe(true);
  const short = await overHttp2("AddImage", [[1, "Bad"], [2, 100], [3, 100], [4, new Uint8Array(8)], [5, 1]]);
  expect(short.status).toBe("3");
}, 60000);
