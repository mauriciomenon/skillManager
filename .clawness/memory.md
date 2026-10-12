# Memory

## Always
- Lock do npx skills = entrada NAO confiavel; erro de leitura/validacao nunca vira "vazio" (LockFile.swift).
- Toda chamada a modelo externo que falha e skill issue: tentar de novo variando o jeito (docs/external-models.md).
- Escrita em arquivo de terceiros so via Backup.safeEdit.

## Lessons
- pi roda so em PRIMEIRO plano (background sai mudo); cursor-agent so com --trust --mode ask; opencode so com -f (ferramentas quebradas).
- Foundation.Scanner colide com o tipo do core: o tipo se chama SkillScanner.
- Tabela nova de schema = migracao nova no fim de Database.migrations; nunca editar migracao existente.
- sed do macOS nao entende \b; usar perl -pi -e para renomear.
- Revisor externo erra: verificar cada achado no codigo (falsos comuns: actor liberado em await, json_extract ausente).
