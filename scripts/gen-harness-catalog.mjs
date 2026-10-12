// Gera Sources/SkillCore/HarnessCatalogData.swift a partir do registro upstream do `npx skills` (src/agents.ts).
// Uso: node scripts/gen-harness-catalog.mjs <agents.ts> <sha-do-commit-upstream> > Sources/SkillCore/HarnessCatalogData.swift
// O catalogo e uma ALLOWLIST de caminhos de skills (nao de formatos de config: isso o upstream nao prova).
import { readFileSync } from 'node:fs';

const [, , file, sha] = process.argv;
if (!file || !sha) { console.error('uso: gen-harness-catalog.mjs <agents.ts> <sha>'); process.exit(2); }
const src = readFileSync(file, 'utf8');

// const codexHome = process.env.CODEX_HOME?.trim() || join(home, '.codex');
const envs = {};
for (const m of src.matchAll(/const (\w+Home) = process\.env\.(\w+)\?\.trim\(\) \|\| join\(home, '([^']+)'\);/g)) {
  envs[m[1]] = { env: m[2], fallback: m[3] };
}

const parts = (args) => [...args.matchAll(/'([^']*)'/g)].map((m) => m[1]).join('/');
const warn = [];

function globalOf(id, expr) {
  expr = expr.trim().replace(/,$/, '');
  if (expr === 'undefined') return '.none';
  if (expr.startsWith('getOpenClawGlobalSkillsDir')) return '.openclaw';
  let m = expr.match(/^join\(home, (.+)\)$/);
  if (m) return `.home(${JSON.stringify(parts(m[1]))})`;
  m = expr.match(/^join\(configHome, (.+)\)$/);
  if (m) return `.xdgConfig(${JSON.stringify(parts(m[1]))})`;
  m = expr.match(/^join\((\w+Home), (.+)\)$/);
  if (m && envs[m[1]]) return `.env(${JSON.stringify(envs[m[1]].env)}, fallback: ${JSON.stringify(envs[m[1]].fallback)}, sub: ${JSON.stringify(parts(m[2]))})`;
  warn.push(`${id}: ${expr}`);
  return '.none';
}

const body = src.slice(src.indexOf('export const agents'));
const out = [];
for (const m of body.matchAll(/^  ('?)([\w-]+)\1: \{\n([\s\S]*?)\n  \},$/gm)) {
  const id = m[2], blk = m[3];
  const name = blk.match(/displayName: '([^']*)'/)?.[1];
  const project = blk.match(/^\s*skillsDir: '([^']*)'/m)?.[1];
  const g = blk.match(/globalSkillsDir: (.+)$/m)?.[1];
  if (!name || !project || g === undefined) { warn.push(`${id}: bloco incompleto`); continue; }
  out.push(`        HarnessSpec(id: ${JSON.stringify(id)}, name: ${JSON.stringify(name)}, projectDir: ${JSON.stringify(project)}, global: ${globalOf(id, g)}),`);
}

console.log(`// GERADO por scripts/gen-harness-catalog.mjs a partir de vercel-labs/skills@${sha} src/agents.ts. NAO edite a mao: regenere.
// Allowlist de caminhos de skills por ferramenta. NAO descreve formato de config (o upstream nao prova isso).
public enum HarnessCatalogData {
    public static let source = "vercel-labs/skills@${sha}"
    public static let entries: [HarnessSpec] = [
${out.join('\n')}
    ]
}`);
if (warn.length) console.error('NAO PARSEADOS:\n' + warn.join('\n'));
console.error(`${out.length} harnesses`);
