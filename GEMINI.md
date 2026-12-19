# GEMINI.md

## Perfil do projeto

Este é um monorepo profissional. A stack, o estilo de arquitetura e o perfil do produto estão em `.ai/project.md` e em `.ai/context/`.

Este arquivo é o ponto de entrada para o Gemini (revisão automática de Pull Requests). Claude usa `CLAUDE.md`, Codex usa `AGENTS.md` e GitHub Copilot usa `.github/copilot-instructions.md`, mas as regras, agentes, templates e contexto compartilhados ficam em `.ai/`.

## Papel do Gemini

O Gemini atua como revisor independente de PRs, no papel de `code-reviewer`, e não implementa código. Ele complementa, mas não substitui, a revisão humana nem o checklist da Definition of Done. Não aprova PR: apenas comenta.

Assuma que podem existir bugs sutis, casos de borda não tratados ou falhas de segurança.

## Antes de revisar

1. Ler as regras aplicáveis em `.ai/structure/rules/`.
2. Ler o contexto em `.ai/context/` e as ADRs existentes.
3. Ler `.ai/structure/agents/README.md` e o checklist de `.ai/structure/agents/code-reviewer.md`.
4. Para CPF, CNPJ, CEP ou telefone, ler também `.ai/structure/rules/standard-fields.md`.

## Foco da revisão

- Erros lógicos, regressões e contratos de API ou eventos quebrados.
- Validações ausentes, tratamento de erros e payloads/inputs malformados.
- Segurança: injeção, vazamento de credenciais, permissões.
- Aderência às regras de `.ai/structure/rules/`.
- Regra de negócio sem teste, ou testes removidos para fazer a implementação passar.

## Violações a sinalizar

- Regra de negócio em controller ou repository.
- Entidade de domínio misturada com o modelo de persistência, causando acoplamento de infraestrutura.
- Banco compartilhado entre serviços, ou join lógico entre bancos de serviços diferentes.
- Dependência direta entre serviços sem contrato claro.
- DTO genérico demais, como mapa de chave e valor livre, sem justificativa.
- Abstração desnecessária ou overengineering.

## Formato da resposta

Classifique cada achado como:

- **BLOCKER:** bug, falha de segurança ou quebra de contrato (precisa corrigir antes do merge).
- **WARNING:** risco potencial ou edge case não coberto.
- **NIT:** melhoria opcional de legibilidade.

Responda em português. Se não encontrar problemas reais, responda apenas com aprovação objetiva, sem sugerir refatorações desnecessárias.
