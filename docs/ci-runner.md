# Runner configurável nos workflows (`CI_RUNNER`)

Guia para aplicar em qualquer repositório com GitHub Actions. Em vez de fixar o `runs-on` em cada job, o runner passa a vir de uma variável de repositório. Assim é possível alternar entre um runner self-hosted e o hospedado pelo GitHub sem abrir PR.

## Como funciona

Em todos os jobs, troque o `runs-on` fixo por:

```yaml
runs-on: ${{ vars.CI_RUNNER || 'ubuntu-latest' }}
```

- Com `CI_RUNNER` definida, o job usa o runner indicado nela.
- Sem a variável (ou vazia), o job usa o runner hospedado `ubuntu-latest`.

## Passo a passo

### 1. Localizar os `runs-on`

```bash
grep -rn "runs-on" .github/workflows/
```

### 2. Substituir em cada job

Antes (exemplos):

```yaml
runs-on: [self-hosted, linux, x64]
```

```yaml
runs-on: ubuntu-latest
```

Depois (em todos):

```yaml
runs-on: ${{ vars.CI_RUNNER || 'ubuntu-latest' }}
```

Aplique em todos os workflows e jobs que devam seguir a variável: CI, deploy, validações. Se algum job precisa de um runner específico (ex.: macOS), deixe-o fixo.

### 3. Documentar no workflow principal

Adicione no topo do arquivo, antes de `name:`:

```yaml
# Runner: a variável de repositório CI_RUNNER define o label (ex.: self-hosted).
# Sem ela, usa o runner hospedado do GitHub (ubuntu-latest).
```

### 4. Definir a variável no GitHub

*Settings → Secrets and variables → Actions → Variables → New repository variable*

- Nome: `CI_RUNNER`
- Valor: label do runner, por exemplo `self-hosted`

Ou pela CLI:

```bash
gh variable set CI_RUNNER --body "self-hosted"
```

### 5. Alternar entre runners

| Objetivo | Ação |
|---|---|
| Usar o self-hosted | `gh variable set CI_RUNNER --body "self-hosted"` |
| Voltar ao hospedado | `gh variable delete CI_RUNNER` |
| Ver o valor atual | `gh variable list` |

A troca vale a partir do próximo run, sem alterar código.

## Validação

1. Faça o commit da mudança nos workflows e abra o PR.
2. Com a variável **ausente**, confirme que os jobs rodam em `ubuntu-latest` (aba *Actions*, seção *Set up job*).
3. Defina `CI_RUNNER`, dispare um novo run e confirme que o job foi para o runner esperado.

## Pontos de atenção

- **Múltiplos labels:** a expressão resulta em string. Um valor como `self-hosted, linux, x64` pode não ser interpretado como lista de labels. Para vários labels, use `fromJSON`, com a variável contendo um JSON:

  ```yaml
  runs-on: ${{ fromJSON(vars.CI_RUNNER || '"ubuntu-latest"') }}
  ```

  ```bash
  gh variable set CI_RUNNER --body '["self-hosted","linux","x64"]'
  ```

- **Runner self-hosted precisa estar online:** com a variável apontando para ele e o runner offline, os jobs ficam na fila. Para voltar rápido, apague a variável.
- **Deploy no self-hosted:** o runner precisa de acesso de rede ao destino (ex.: VPS via SSH) e das ferramentas que as actions usadas exigem (Docker, Node, Java etc.).
- **Segurança em repositórios públicos:** runner self-hosted executa código de PRs. Em repositório público, evite-o para PRs de forks.
- **Variável de repositório, não segredo:** `vars.*` não é mascarada nos logs. Use apenas labels, nunca credenciais.
- **Variável por ambiente/organização:** `vars.CI_RUNNER` também pode ser definida no nível da organização para valer em vários repositórios; a do repositório tem precedência.

## Referência (projeto de origem)

Implementado no `app-narrota` pelos commits `55798c6` (introdução no CI e na validação, com menos disparos de Actions) e `eb7c21d` (PR #52, extensão a todos os workflows, inclusive deploy). Jobs alterados: `backend` e `app` (`ci.yml`), `build-and-push` e `deploy` (`deploy.yml`), `validate` (`validate-ai-structure.yml`).
