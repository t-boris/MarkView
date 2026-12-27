// UI Studio's test database (DEC-016). MarkView runs this in the application's folder with Node, so that it uses the
// project's own PostgreSQL driver (`postgres` or `pg`). It only ever connects to the server named in MARKVIEW_STUDIO_DB_URL,
// which MarkView has checked to be on this computer, and it only creates, fills and drops the database named in
// MARKVIEW_STUDIO_DB_NAME. The address holds a password: it comes through the environment and is never printed.
//
//   status   {"exists": bool, "mark": string}       the test database and the mark of the seed it was filled with
//   create   {"created": bool}                      MARKVIEW_STUDIO_DB_FRESH=1 drops an existing one first
//   drop     {"dropped": bool}
//   schema   text                                   the tables, columns, enumerations and constraints, for the assistant
//   exec     {"ok": true}                           runs the SQL on standard input in one transaction, then sets
//                                                   MARKVIEW_STUDIO_DB_MARK as the database's mark
//   has      {"missing": [value]}                   standard input {"table","column","values"}: the values no row has in
//                                                   that column
// A failure prints one line on standard error and exits 1.
"use strict";

const { createRequire } = require("node:module");
const path = require("node:path");

const appRequire = createRequire(path.join(process.cwd(), "package.json"));

function driver() {
  for (const name of ["postgres", "pg"]) {
    try {
      return { name, module: appRequire(name) };
    } catch (error) {
      if (error && error.code !== "MODULE_NOT_FOUND") throw error;
    }
  }
  throw new Error("The project has neither the `postgres` nor the `pg` package, so MarkView cannot reach its database.");
}

/** One connection: `run` executes SQL text (several statements allowed) and returns the rows of the last one. */
async function connect(url) {
  const found = driver();
  if (found.name === "postgres") {
    const make = typeof found.module === "function" ? found.module : found.module.default;
    const sql = make(url, { max: 1, prepare: false, onnotice: () => {}, connect_timeout: 10 });
    return {
      run: async (text) => {
        const result = await sql.unsafe(text);
        const last = Array.isArray(result[0]) ? result[result.length - 1] : result;
        return Array.from(last || []);
      },
      end: () => sql.end({ timeout: 2 }),
    };
  }
  const Client = found.module.Client || found.module.default.Client;
  const client = new Client({ connectionString: url, connectionTimeoutMillis: 10000 });
  await client.connect();
  return {
    run: async (text) => {
      const result = await client.query(text);
      return (Array.isArray(result) ? result[result.length - 1] : result).rows || [];
    },
    end: () => client.end(),
  };
}

function withDatabase(url, name) {
  const next = new URL(url);
  next.pathname = "/" + name;
  return next.toString();
}

const identifier = (name) => '"' + name.replace(/"/g, '""') + '"';
const literal = (text) => "'" + String(text).replace(/'/g, "''") + "'";
const MARK = "markview-ui-studio:";

async function exists(admin, name) {
  return (await admin.run(`select 1 from pg_database where datname = ${literal(name)}`)).length > 0;
}

async function mark(admin, name) {
  const rows = await admin.run(
    `select shobj_description(oid, 'pg_database') as comment from pg_database where datname = ${literal(name)}`,
  );
  const comment = rows.length > 0 && rows[0].comment ? String(rows[0].comment) : "";
  return comment.startsWith(MARK) ? comment.slice(MARK.length) : "";
}

async function schemaText(db) {
  const visible = "not in ('pg_catalog', 'information_schema', 'drizzle')";
  const columns = await db.run(
    `select table_schema, table_name, column_name, udt_name, is_nullable, column_default
       from information_schema.columns where table_schema ${visible} order by table_schema, table_name, ordinal_position`,
  );
  const enums = await db.run(
    `select t.typname as name, string_agg(e.enumlabel, ', ' order by e.enumsortorder) as labels
       from pg_type t join pg_enum e on e.enumtypid = t.oid group by t.typname order by t.typname`,
  );
  const constraints = await db.run(
    `select c.conrelid::regclass::text as relation, c.contype as kind, pg_get_constraintdef(c.oid) as definition
       from pg_constraint c join pg_namespace n on n.oid = c.connamespace
      where n.nspname ${visible} and c.conrelid <> 0 order by 1, 2`,
  );
  const tables = new Map();
  for (const column of columns) {
    const name = column.table_schema === "public" ? column.table_name : `${column.table_schema}.${column.table_name}`;
    let text = `${column.column_name} ${column.udt_name}`;
    if (column.is_nullable === "NO") text += " not null";
    if (column.column_default) text += ` default ${String(column.column_default).slice(0, 60)}`;
    tables.set(name, [...(tables.get(name) || []), text]);
  }
  // Rows the migrations themselves made (a default workspace, lookup values): the seed must not insert them again.
  const present = new Map();
  for (const name of tables.keys()) {
    const relation = name.split(".").map(identifier).join(".");
    const rows = await db.run(`select row_to_json(t)::text as row from ${relation} t limit 3`);
    if (rows.length > 0) present.set(name, rows.map((one) => String(one.row).slice(0, 400)));
  }
  const lines = [];
  if (enums.length > 0) {
    lines.push("Enumerations:");
    for (const one of enums) lines.push(`- ${one.name}: ${one.labels}`);
  }
  lines.push("Tables:");
  for (const [name, list] of tables) {
    lines.push(`- ${name}`);
    for (const column of list) lines.push(`    ${column}`);
    for (const constraint of constraints) {
      if (constraint.relation !== name && constraint.relation !== `"${name}"`) continue;
      lines.push(`    constraint: ${String(constraint.definition).slice(0, 300)}`);
    }
    for (const row of present.get(name) || []) lines.push(`    already has the row: ${row}`);
  }
  return lines.join("\n");
}

async function readInput() {
  let text = "";
  for await (const chunk of process.stdin) text += chunk;
  return text;
}

async function main() {
  const command = process.argv[2];
  const base = process.env.MARKVIEW_STUDIO_DB_URL;
  const name = process.env.MARKVIEW_STUDIO_DB_NAME || "";
  if (!base || !/^[a-z0-9_]{1,63}$/.test(name) || !name.endsWith("_markview_studio")) {
    throw new Error("The test database is not named.");
  }
  if (new URL(base).pathname === "/" + name) throw new Error("The test database cannot be the project's own database.");

  if (command === "status" || command === "create" || command === "drop") {
    const admin = await connect(base);
    try {
      const found = await exists(admin, name);
      if (command === "status") {
        console.log(JSON.stringify({ exists: found, mark: found ? await mark(admin, name) : "" }));
        return;
      }
      const drops = command === "drop" || process.env.MARKVIEW_STUDIO_DB_FRESH === "1";
      if (found && drops) await admin.run(`drop database ${identifier(name)} with (force)`);
      if (command === "drop") {
        console.log(JSON.stringify({ dropped: found }));
        return;
      }
      const creates = !found || drops;
      if (creates) await admin.run(`create database ${identifier(name)}`);
      console.log(JSON.stringify({ created: creates }));
    } finally {
      await admin.end();
    }
    return;
  }

  const db = await connect(withDatabase(base, name));
  try {
    if (command === "schema") {
      console.log(await schemaText(db));
    } else if (command === "exec") {
      const text = await readInput();
      const seedMark = process.env.MARKVIEW_STUDIO_DB_MARK || "";
      if (!/^[a-z0-9]{0,64}$/.test(seedMark)) throw new Error("The seed's mark is not valid.");
      await db.run(
        `begin;\n${text}\n;comment on database ${identifier(name)} is ${literal(MARK + seedMark)};\ncommit;`,
      );
      console.log(JSON.stringify({ ok: true }));
    } else if (command === "has") {
      const ask = JSON.parse(await readInput());
      const name = /^[A-Za-z_][A-Za-z0-9_]*$/;
      const table = String(ask.table || "").split(".");
      if (table.length > 2 || !table.every((part) => name.test(part)) || !name.test(ask.column) || !Array.isArray(ask.values)) {
        throw new Error("The lookup is not valid.");
      }
      const missing = [];
      for (const value of ask.values.slice(0, 20)) {
        const rows = await db.run(
          `select 1 from ${table.map(identifier).join(".")} where ${identifier(ask.column)}::text = ${literal(value)} limit 1`,
        );
        if (rows.length === 0) missing.push(String(value));
      }
      console.log(JSON.stringify({ missing }));
    } else {
      throw new Error("Unknown command.");
    }
  } finally {
    await db.end();
  }
}

main().catch((error) => {
  const detail = [error && error.message, error && error.detail, error && error.where].filter(Boolean).join(" · ");
  console.error(String(detail || error).replace(/postgres(ql)?:\/\/[^\s]+/g, "postgres://…").slice(0, 2000));
  process.exit(1);
});
