# Revisão Automática de PR pelo Gemini: Projeto

Modelo reutilizável da revisão automática de Pull Requests pelo Gemini. O Gemini atua só como
revisor (papel `code-reviewer`): comenta o PR e **não** escreve no repositório. As regras que ele
segue estão em `GEMINI.md`, na raiz, que aponta para `.ai/`.

## Contexto

- Projeto:
- Branch de produção:
- Autenticação (chave de API, Vertex AI ou Code Assist):
- Runner (hospedado ou self-hosted com Docker):

## Pré-requisitos

- [ ] `GEMINI.md` na raiz, apontando para `.ai/` (o validador confere).
- [ ] Secret `GEMINI_API_KEY` em Settings > Secrets and variables > Actions (ou as variáveis do provedor escolhido).
- [ ] Runner com Docker: o review sobe o servidor MCP do GitHub por `docker run`. Em runner self-hosted sem Docker, o job falha.
- [ ] Opcional: variável `APP_ID` e secret `APP_PRIVATE_KEY` para comentar como GitHub App; sem eles usa o `GITHUB_TOKEN`.
- [ ] Opcional: variável `GEMINI_MODEL` para fixar o modelo.
- [ ] `.gemini/` e `gha-creds-*.json` no `.gitignore`.

## Parâmetros a substituir

| Placeholder | Descrição | Exemplo |
|---|---|---|
| `<BRANCH_PROD>` | Branch de produção (alvo de PR que dispara a revisão) | `main` |

## Como usar

1. Copiar o primeiro bloco para `.github/workflows/gemini-dispatch.yml` e o segundo para `.github/workflows/gemini-review.yml`.
2. Substituir os placeholders e configurar o secret `GEMINI_API_KEY`.
3. Abrir um PR para `develop` ou `<BRANCH_PROD>`: a revisão roda sozinha. Para pedir de novo, comentar `@gemini-cli /review` (apenas OWNER, MEMBER ou COLLABORATOR).
4. Rodar `actionlint .github/workflows/*.yml` e `bash scripts/validate-ai-structure.sh`.

## Garantias do modelo

- Somente leitura de código: `contents: read` e `tools.core` vazio, sem shell nem edição de arquivos.
- Ferramentas do GitHub limitadas a `pull_request_read`, `add_comment_to_pending_review` e `pull_request_review_write`.
- Sem os comandos `fix`, `approve` e `triage`: implementar e aprovar continuam no fluxo de branch e PR (`.ai/structure/rules/git-workflow.md`).
- PR de fork não é revisado (os secrets não são expostos).
- O comentário do usuário entra por variável de ambiente, nunca interpolado no script.
- Mesmo runner configurável por `CI_RUNNER` dos demais workflows (`.ai/structure/rules/ci.md`).

## Limitações

- `google-github-actions/run-gemini-cli@main` não está fixado por SHA; fixar após validar a versão.
- Em comentário `/review`, o checkout é o da branch padrão, não o do PR; o diff é lido pela API do GitHub.
- A revisão do Gemini complementa a revisão humana e o checklist de Definition of Done; não os substitui.

## Workflow: dispatch

```yaml
name: '🔀 Gemini Dispatch'

# Revisão automática de PR pelo Gemini (somente review; o Gemini não escreve no repo).
# - PR aberto para main/develop (que não seja de fork): revisão automática.
# - Comentário em PR começando com "@gemini-cli /review" por OWNER/MEMBER/COLLABORATOR.
# Runner: a variável CI_RUNNER define os labels; sem ela usa ubuntu-latest.
# Secret necessário: GEMINI_API_KEY.

on:
  pull_request:
    types:
      - 'opened'
    branches:
      - 'develop'
      - '<BRANCH_PROD>'
  issue_comment:
    types:
      - 'created'

defaults:
  run:
    shell: 'bash'

jobs:
  dispatch:
    if: |-
      (
        github.event_name == 'pull_request' &&
        github.event.pull_request.head.repo.fork == false
      ) || (
        github.event_name == 'issue_comment' &&
        github.event.issue.pull_request &&
        github.event.sender.type == 'User' &&
        startsWith(github.event.comment.body, '@gemini-cli /review') &&
        contains(fromJSON('["OWNER", "MEMBER", "COLLABORATOR"]'), github.event.comment.author_association)
      )
    runs-on: ${{ vars.CI_RUNNER || 'ubuntu-latest' }}
    permissions:
      contents: 'read'
      issues: 'write'
      pull-requests: 'write'
    outputs:
      additional_context: '${{ steps.extract_command.outputs.additional_context }}'
    steps:
      - name: 'Mint identity token'
        id: 'mint_identity_token'
        if: |-
          ${{ vars.APP_ID }}
        uses: 'actions/create-github-app-token@29824e69f54612133e76f7eaac726eef6c875baf' # ratchet:actions/create-github-app-token@v2
        with:
          app-id: '${{ vars.APP_ID }}'
          private-key: '${{ secrets.APP_PRIVATE_KEY }}'
          permission-contents: 'read'
          permission-issues: 'write'
          permission-pull-requests: 'write'

      - name: 'Extract command'
        id: 'extract_command'
        uses: 'actions/github-script@ed597411d8f924073f98dfc5c65a23a2325f34cd' # ratchet:actions/github-script@v8
        env:
          REQUEST: '${{ github.event.comment.body }}'
        with:
          script: |
            const request = process.env.REQUEST || '';
            const additionalContext = request.replace(/^@gemini-cli \/review/, '').trim();
            core.setOutput('additional_context', additionalContext);

      - name: 'Acknowledge request'
        env:
          GITHUB_TOKEN: '${{ steps.mint_identity_token.outputs.token || secrets.GITHUB_TOKEN || github.token }}'
          ISSUE_NUMBER: '${{ github.event.pull_request.number || github.event.issue.number }}'
          MESSAGE: |-
            🤖 Hi @${{ github.actor }}, I've received your request, and I'm working on it now! You can track my progress [in the logs](${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}) for more details.
          REPOSITORY: '${{ github.repository }}'
        run: |-
          gh issue comment "${ISSUE_NUMBER}" \
            --body "${MESSAGE}" \
            --repo "${REPOSITORY}"

  review:
    needs: 'dispatch'
    uses: './.github/workflows/gemini-review.yml'
    permissions:
      contents: 'read'
      id-token: 'write'
      issues: 'write'
      pull-requests: 'write'
    with:
      additional_context: '${{ needs.dispatch.outputs.additional_context }}'
    secrets: 'inherit'

  failure-comment:
    needs:
      - 'dispatch'
      - 'review'
    if: |-
      ${{ always() && (needs.dispatch.result == 'failure' || needs.review.result == 'failure') }}
    runs-on: ${{ vars.CI_RUNNER || 'ubuntu-latest' }}
    permissions:
      contents: 'read'
      issues: 'write'
      pull-requests: 'write'
    steps:
      - name: 'Send failure comment'
        env:
          GITHUB_TOKEN: '${{ secrets.GITHUB_TOKEN || github.token }}'
          ISSUE_NUMBER: '${{ github.event.pull_request.number || github.event.issue.number }}'
          MESSAGE: |-
            🤖 I'm sorry @${{ github.actor }}, but I was unable to process your request. Please [see the logs](${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}) for more details.
          REPOSITORY: '${{ github.repository }}'
        run: |-
          gh issue comment "${ISSUE_NUMBER}" \
            --body "${MESSAGE}" \
            --repo "${REPOSITORY}"
```

## Workflow: review

```yaml
name: '🔎 Gemini Review'

on:
  workflow_call:
    inputs:
      additional_context:
        type: 'string'
        description: 'Any additional context from the request'
        required: false

concurrency:
  group: '${{ github.workflow }}-review-${{ github.event_name }}-${{ github.event.pull_request.number || github.event.issue.number }}'
  cancel-in-progress: true

defaults:
  run:
    shell: 'bash'

jobs:
  review:
    runs-on: ${{ vars.CI_RUNNER || 'ubuntu-latest' }}
    timeout-minutes: 7
    permissions:
      contents: 'read'
      id-token: 'write'
      issues: 'write'
      pull-requests: 'write'
    steps:
      - name: 'Mint identity token'
        id: 'mint_identity_token'
        if: |-
          ${{ vars.APP_ID }}
        uses: 'actions/create-github-app-token@29824e69f54612133e76f7eaac726eef6c875baf' # ratchet:actions/create-github-app-token@v2
        with:
          app-id: '${{ vars.APP_ID }}'
          private-key: '${{ secrets.APP_PRIVATE_KEY }}'
          permission-contents: 'read'
          permission-issues: 'write'
          permission-pull-requests: 'write'

      - name: 'Checkout repository'
        uses: 'actions/checkout@8e8c483db84b4bee98b60c0593521ed34d9990e8' # ratchet:actions/checkout@v6
        with:
          persist-credentials: false

      - name: 'Prepare prompt context'
        shell: 'bash'
        run: |-
          mkdir -p .gemini
          jq -n \
            --arg repo "${REPOSITORY}" \
            --arg pr "${PULL_REQUEST_NUMBER}" \
            --arg context "${ADDITIONAL_CONTEXT}" \
            '{repository: $repo, pull_request_number: $pr, additional_context: $context}' > .gemini/context.json
        env:
          REPOSITORY: '${{ github.repository }}'
          PULL_REQUEST_NUMBER: '${{ github.event.pull_request.number || github.event.issue.number }}'
          ADDITIONAL_CONTEXT: '${{ inputs.additional_context }}'

      - name: 'Run Gemini pull request review'
        uses: 'google-github-actions/run-gemini-cli@main' # ratchet:exclude
        id: 'gemini_pr_review'
        env:
          GEMINI_CLI_TRUST_WORKSPACE: 'true'
          GITHUB_TOKEN: '${{ steps.mint_identity_token.outputs.token || secrets.GITHUB_TOKEN || github.token }}'
          ISSUE_TITLE: '${{ github.event.pull_request.title || github.event.issue.title }}'
          ISSUE_BODY: '${{ github.event.pull_request.body || github.event.issue.body }}'
          PULL_REQUEST_NUMBER: '${{ github.event.pull_request.number || github.event.issue.number }}'
          REPOSITORY: '${{ github.repository }}'
          ADDITIONAL_CONTEXT: '${{ inputs.additional_context }}'
          GEMINI_API_KEY: '${{ secrets.GEMINI_API_KEY }}'
        with:
          gcp_location: '${{ vars.GOOGLE_CLOUD_LOCATION }}'
          gcp_project_id: '${{ vars.GOOGLE_CLOUD_PROJECT }}'
          gcp_service_account: '${{ vars.SERVICE_ACCOUNT_EMAIL }}'
          gcp_workload_identity_provider: '${{ vars.GCP_WIF_PROVIDER }}'
          gemini_api_key: '${{ secrets.GEMINI_API_KEY }}'
          gemini_cli_version: '${{ vars.GEMINI_CLI_VERSION }}'
          gemini_debug: '${{ fromJSON(vars.GEMINI_DEBUG || vars.ACTIONS_STEP_DEBUG || false) }}'
          gemini_model: '${{ vars.GEMINI_MODEL }}'
          google_api_key: '${{ secrets.GOOGLE_API_KEY }}'
          use_gemini_code_assist: '${{ vars.GOOGLE_GENAI_USE_GCA }}'
          use_vertex_ai: '${{ vars.GOOGLE_GENAI_USE_VERTEXAI }}'
          upload_artifacts: '${{ vars.UPLOAD_ARTIFACTS }}'
          workflow_name: 'gemini-review'
          github_pr_number: '${{ github.event.pull_request.number }}'
          settings: |-
            {
              "model": {
                "maxSessionTurns": 25
              },
              "telemetry": {
                "enabled": true,
                "target": "local",
                "outfile": ".gemini/telemetry.log"
              },
              "mcpServers": {
                "github": {
                  "command": "docker",
                  "args": [
                    "run",
                    "-i",
                    "--rm",
                    "-e",
                    "GITHUB_PERSONAL_ACCESS_TOKEN",
                    "ghcr.io/github/github-mcp-server:v0.27.0"
                  ],
                  "includeTools": [
                    "add_comment_to_pending_review",
                    "pull_request_read",
                    "pull_request_review_write"
                  ],
                  "env": {
                    "GITHUB_PERSONAL_ACCESS_TOKEN": "${GITHUB_TOKEN}"
                  }
                }
              },
              "tools": {
                "core": []
              }
            }
          extensions: |
            [
              "https://github.com/gemini-cli-extensions/code-review"
            ]
          prompt: '/pr-code-review'
```
