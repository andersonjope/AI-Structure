#!/usr/bin/env bash
# Valida a integridade da governanca em .ai/:
#   1. Todo caminho `.ai/**/*.md` referenciado em algum arquivo .md do repo precisa existir.
#   2. Todo slug de agente citado nas matrizes de roteamento (linhas com "->" ou na
#      tabela de .ai/structure/agents/README.md) precisa corresponder a um arquivo
#      real em .ai/structure/agents/.
#   3. Todo arquivo real em .ai/structure/agents/ precisa aparecer, como slug entre
#      crases, no roster de AGENTS.md ("Papeis disponiveis") e de CLAUDE.md (time
#      tecnico) — evita agente orfao, nunca listado como papel disponivel.
#   4. Toda skill em .claude/skills/<nome>/SKILL.md precisa ter frontmatter com
#      `name` igual ao diretorio e `description` preenchida.
#   6. .agents/skills (lida por Codex e Copilot) precisa ser copia fiel de .claude/skills
#      (gerada por scripts/sync-skills.sh).
#   7. Entry points (CLAUDE.md, AGENTS.md, GEMINI.md, copilot) existem e apontam para .ai/.
#   5. Perfil do projeto (.ai/project.md): `status` precisa ser um valor valido; com
#      `status: inicializado`, os campos estilo/backend/frontend/banco precisam estar
#      preenchidos, nenhum marcador `<!-- TEMPLATE:... -->` pode restar e nenhum termo
#      de stack nao escolhida (linhas TERMOS de .ai/structure/stacks.md) pode restar.
#      Com `inicializado`, o proprio catalogo stacks.md sai da checagem 1 (cita arquivos
#      removidos de proposito).
#
# Uso: scripts/validate-ai-structure.sh
# Saida: exit 0 se tudo ok, exit 1 se encontrar qualquer inconsistencia.

set -uo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"

status=0

# Lista os arquivos do projeto (separados por NUL), sem dependencias e sem saida de build:
# em repositorio git, os versionados e os nao versionados que nao estao no .gitignore
# (node_modules, target, dist, .env ficam de fora); fora do git, uma lista com exclusoes basicas.
repo_files() {
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git ls-files -z --cached --others --exclude-standard
  else
    find . -type f \
      -not -path './.git/*' -not -path '*/node_modules/*' -not -path '*/target/*' \
      -not -path '*/dist/*' -not -path '*/build/*' -not -path '*/coverage/*' -print0 | sed -z 's#^\./##'
  fi
}

profile_status=""
[ -f .ai/project.md ] && profile_status="$(sed -n 's/^status:[[:space:]]*\([a-z-]*\).*/\1/p' .ai/project.md | head -1)"
link_exclude=""
[ "$profile_status" = "inicializado" ] && link_exclude="--exclude=stacks.md"

echo "== 1. Links .ai/**/*.md =="
missing_links=""
while IFS= read -r path; do
  [ -f "$path" ] || missing_links="${missing_links}${path}"$'\n'
done < <(repo_files | grep -zE '\.md$' | { [ -n "$link_exclude" ] && grep -zvE '(^|/)stacks\.md$' || cat; } | xargs -0 grep -ohsE '\.ai/[A-Za-z0-9_./-]+\.md' | sort -u)

if [ -n "$missing_links" ]; then
  echo "FALHA: referencias a arquivos .ai/*.md inexistentes:"
  echo "$missing_links" | sed '/^$/d' | sed 's/^/  - /'
  status=1
else
  echo "OK"
fi

echo
echo "== 2. Slugs de agente nas matrizes de roteamento =="
agents_dir=".ai/structure/agents"
real_agents="$(find "$agents_dir" -maxdepth 1 -name '*.md' ! -name 'README.md' -exec basename {} .md \; | sort)"

to_slug() {
  # "Domain Designer" -> "domain-designer" ; "domain-designer" -> "domain-designer"
  echo "$1" | tr '[:upper:]' '[:lower:]' | tr ' ' '-'
}

bad_routing=""
routing_lines="$(grep -rn -- '->' --include='*.md' CLAUDE.md AGENTS.md GEMINI.md .github/copilot-instructions.md "$agents_dir/README.md" 2>/dev/null || true)"
while IFS= read -r line; do
  [ -z "$line" ] && continue
  file="${line%%:*}"
  rest="${line#*:}"
  content="${rest#*:}"
  # a linha segue o padrao "Descricao da tarefa: agente1 -> agente2 -> agente3."
  # descarta a descricao da tarefa (antes do primeiro ':' restante) para nao
  # tratar palavras do enunciado (ex: "Frontend Ionic Angular") como agente.
  case "$content" in
    *:*) chain="${content#*:}" ;;
    *) chain="$content" ;;
  esac
  # extrai tokens entre backticks OU sequencias de Palavras-Com-Maiuscula separadas por espaco
  tokens="$(echo "$chain" | grep -oE '`[a-zA-Z][a-zA-Z0-9 -]*`|\b([A-Z][a-z]+ )+[A-Z][a-z]+\b' | tr -d '`')"
  while IFS= read -r token; do
    [ -z "$token" ] && continue
    slug="$(to_slug "$token")"
    if ! printf '%s\n' "$real_agents" | grep -qx "$slug"; then
      bad_routing="${bad_routing}${file}: \"${token}\" -> esperado agente \`${slug}\` inexistente em ${agents_dir}/"$'\n'
    fi
  done <<< "$tokens"
done <<< "$routing_lines"

# tabela markdown de .ai/structure/agents/README.md (celulas com `slug`)
table_tokens="$(grep -E '^\| .* \| `' "$agents_dir/README.md" | grep -oE '`[a-z][a-z0-9-]*`' | tr -d '`' | sort -u)"
while IFS= read -r slug; do
  [ -z "$slug" ] && continue
  if ! printf '%s\n' "$real_agents" | grep -qx "$slug"; then
    bad_routing="${bad_routing}${agents_dir}/README.md: tabela cita \`${slug}\`, agente inexistente"$'\n'
  fi
done <<< "$table_tokens"

if [ -n "$bad_routing" ]; then
  echo "FALHA: matrizes de roteamento citam agentes que nao existem como arquivo:"
  echo "$bad_routing" | sed '/^$/d' | sed 's/^/  - /'
  status=1
else
  echo "OK"
fi

echo
echo "== 3. Agentes orfaos (arquivo existe mas nao esta listado nos entry points) =="
orphans=""
roster_files="AGENTS.md CLAUDE.md"
for roster_file in $roster_files; do
  while IFS= read -r agent; do
    [ -z "$agent" ] && continue
    grep -q "\`${agent}\`" "$roster_file" || orphans="${orphans}${roster_file}: falta \`${agent}\`"$'\n'
  done <<< "$real_agents"
done

if [ -n "$orphans" ]; then
  echo "FALHA: agentes sem entrada no roster de algum entry point:"
  echo "$orphans" | sed '/^$/d' | sed 's/^/  - /'
  status=1
else
  echo "OK"
fi

echo
echo "== 4. Skills em .claude/skills =="
bad_skills=""
if [ -d .claude/skills ]; then
  for dir in .claude/skills/*/; do
    [ -d "$dir" ] || continue
    skill="$(basename "$dir")"
    file="${dir}SKILL.md"
    if [ ! -f "$file" ]; then
      bad_skills="${bad_skills}${skill}: falta SKILL.md"$'\n'
      continue
    fi
    front="$(awk 'NR==1 && $0!="---"{exit} NR>1 && $0=="---"{exit} NR>1{print}' "$file")"
    name="$(printf '%s\n' "$front" | sed -n 's/^name:[[:space:]]*//p' | head -1)"
    desc="$(printf '%s\n' "$front" | sed -n 's/^description:[[:space:]]*//p' | head -1)"
    [ "$name" = "$skill" ] || bad_skills="${bad_skills}${skill}: frontmatter 'name' (\"${name}\") diferente do diretorio"$'\n'
    [ -n "$desc" ] || bad_skills="${bad_skills}${skill}: frontmatter sem 'description'"$'\n'
  done
fi

if [ -n "$bad_skills" ]; then
  echo "FALHA: skills invalidas:"
  echo "$bad_skills" | sed '/^$/d' | sed 's/^/  - /'
  status=1
else
  echo "OK"
fi

echo
echo "== 5. Perfil do projeto (.ai/project.md) =="
profile_errors=""

# Valor de um campo do manifesto (primeira palavra, sem comentario).
profile_get() {
  sed -n "s/^[[:space:]]*$1:[[:space:]]*\([^[:space:]#]*\).*/\1/p" .ai/project.md | head -1
}

if [ ! -f .ai/project.md ]; then
  profile_errors="${profile_errors}.ai/project.md ausente"$'\n'
else
  case "$profile_status" in
    nao-inicializado|em-andamento) ;;
    inicializado)
      for campo in estilo backend frontend banco; do
        [ -n "$(profile_get "$campo")" ] || profile_errors="${profile_errors}status inicializado, mas o campo '${campo}' esta vazio em .ai/project.md"$'\n'
      done

      leftover="$(repo_files | grep -zE '\.md$' | xargs -0 grep -nHsE '^<!-- TEMPLATE:' || true)"
      [ -z "$leftover" ] || profile_errors="${profile_errors}restam marcadores de template:"$'\n'"${leftover}"$'\n'

      # Termos de stack nao escolhida (linhas TERMOS/EXCLUIR de stacks.md).
      catalog=".ai/structure/stacks.md"
      if [ -f "$catalog" ]; then
        excludes="$(sed -n 's/^EXCLUIR[[:space:]]*//p' "$catalog")"
        while IFS= read -r rule; do
          [ -z "$rule" ] && continue
          spec="${rule#TERMOS }"
          chave="${spec%%=*}"
          resto="${spec#*=}"
          valor="${resto%% :: *}"
          regex="${resto#* :: }"
          atual=""
          [ "$chave" != "exemplo" ] && atual="$(profile_get "$chave")"
          aplica=0
          if [ "$chave" = "exemplo" ] && [ "$valor" = "sempre" ]; then aplica=1
          elif [ -n "$atual" ] && [ "$atual" = "$valor" ]; then aplica=1
          elif [ "$valor" = "outro" ] && [[ "$atual" == outro* ]]; then aplica=1
          fi
          [ "$aplica" -eq 1 ] || continue

          hits="$(repo_files | xargs -0 grep -IHniEs "$regex" 2>/dev/null | grep -v 'ok-stack' || true)"
          if [ -n "$excludes" ] && [ -n "$hits" ]; then
            while IFS= read -r ex; do
              [ -z "$ex" ] && continue
              hits="$(printf '%s\n' "$hits" | awk -v p="$ex" 'index($0,p)!=1' || true)"
            done <<< "$excludes"
          fi
          if [ -n "$hits" ]; then
            total="$(printf '%s\n' "$hits" | sed '/^$/d' | wc -l)"
            arquivos="$(printf '%s\n' "$hits" | cut -d: -f1 | sort -u | wc -l)"
            profile_errors="${profile_errors}termos de '${chave}=${valor}' ainda presentes (${total} ocorrencias em ${arquivos} arquivos; padrao: ${regex}):"$'\n'"$(printf '%s\n' "$hits" | cut -d: -f1,2 | head -15)"$'\n'
          fi
        done < <(grep '^TERMOS ' "$catalog")
      fi
      ;;
    *) profile_errors="${profile_errors}status invalido: \"${profile_status}\" (use nao-inicializado, em-andamento ou inicializado)"$'\n' ;;
  esac
fi

if [ -n "$profile_errors" ]; then
  echo "FALHA: perfil do projeto inconsistente:"
  echo "$profile_errors" | sed '/^$/d' | sed 's/^/  - /'
  status=1
else
  echo "OK"
fi

echo
echo "== 6. Skills sincronizadas (.claude/skills x .agents/skills) =="
if [ -d .claude/skills ]; then
  if bash scripts/sync-skills.sh --check; then
    echo "OK"
  else
    echo "FALHA: .agents/skills difere de .claude/skills. Rode: bash scripts/sync-skills.sh"
    status=1
  fi
else
  echo "OK"
fi

echo
echo "== 7. Entry points apontam para .ai/ =="
bad_entry=""
for entry in CLAUDE.md AGENTS.md GEMINI.md .github/copilot-instructions.md; do
  if [ ! -f "$entry" ]; then
    bad_entry="${bad_entry}${entry}: arquivo inexistente"$'\n'
  elif ! grep -q '\.ai/' "$entry"; then
    bad_entry="${bad_entry}${entry}: nao referencia .ai/"$'\n'
  fi
done

if [ -n "$bad_entry" ]; then
  echo "FALHA: entry points invalidos:"
  echo "$bad_entry" | sed '/^$/d' | sed 's/^/  - /'
  status=1
else
  echo "OK"
fi

echo
if [ "$status" -eq 0 ]; then
  echo "Validacao da estrutura .ai/ passou."
else
  echo "Validacao da estrutura .ai/ FALHOU."
fi

exit "$status"
