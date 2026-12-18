#!/usr/bin/env bash
# Séquence 0.4 : vérifie la PR du contrat et VOTRE case « Validé par ».
# Ce script ne modifie rien : il trouve la PR du contrat, regarde votre branche, votre case et
# les commits, signale ce qui ferait échouer le check `hygiene`, et affiche la prochaine commande.
# Vous faites vous-même chaque étape (README 0.4) ; lancez-le autant de fois que nécessaire :
#   ./scripts/verifie-contrat.sh
# Login détecté avec `gh api user` ; sinon : LOGIN=<votre-login> ./scripts/verifie-contrat.sh
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

if [ -t 1 ]; then G="\033[32m"; R="\033[31m"; Y="\033[33m"; B="\033[1m"; N="\033[0m"
else G=""; R=""; Y=""; B=""; N=""; fi
errors=0
ok() { echo -e "  ${G}✅${N} $*"; }
ko() { echo -e "  ${R}❌${N} $*"; errors=$((errors + 1)); }
warn() { echo -e "  ${Y}⚠️${N}  $*"; }
hint() { echo "     ↳ $*"; }

LOGIN=${LOGIN:-$(gh api user -q .login 2>/dev/null || true)}
REPO=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true)
if [ -z "$LOGIN" ] || [ -z "$REPO" ]; then
  echo "gh ne répond pas (login ou dépôt introuvable) : lancez-le dans le Codespace du dépôt de l'équipe,"
  echo "ou avec LOGIN=<votre-login> $0"; exit 2
fi
git fetch -q origin 2>/dev/null || warn "git fetch impossible : état distant peut-être ancien"
echo -e "${B}Contrat d'interface, vu par @$LOGIN${N} ($REPO)"

# Étiquette de chaque rôle sur la ligne « Validé par », et mot à mettre dans la commande sed
label() { case $1 in api) echo API ;; worker) echo Worker ;; infra) echo Plateforme ;; ops) echo "CI & Ops" ;; esac; }
sedkey() { case $1 in ops) echo Ops ;; *) label "$1" ;; esac; }
roles_of() {  # rôles (api worker infra ops) d'une colonne « Rôle(s) » de EQUIPE.md
  local r; r=$(tr '[:upper:]' '[:lower:]' <<<"$1")
  grep -q api <<<"$r" && echo api; grep -q worker <<<"$r" && echo worker
  grep -Eq 'plateforme|infra' <<<"$r" && echo infra; grep -q ops <<<"$r" && echo ops
}
box() { grep -o "$(sedkey "$2") [☐☑]" <<<"$1" | tail -c 4; }  # ☐, ☑ ou vide

# --- 1. L'équipe sur main -----------------------------------------------------------
echo -e "\n${B}1. Équipe (sur main)${N}"
equipe=$(git show origin/main:EQUIPE.md 2>/dev/null || cat EQUIPE.md)
if grep -q '@LOGIN_' <<<"$equipe" || git show origin/main:.github/CODEOWNERS 2>/dev/null | grep -Ev '^[[:space:]]*#' | grep -q '@LOGIN_'; then
  ko "Il reste des @LOGIN_ sur main : toutes les PR d'inscription (0.3) ne sont pas mergées"
  hint "tant que c'est le cas, hygiene refuse la PR du contrat. Finissez la 0.3 d'abord (./scripts/verifie-inscription.sh)"
fi
myrow=$(grep -Ei "^\|[[:space:]]*@$LOGIN[[:space:]]*\|" <<<"$equipe" || true)
myroles=$(roles_of "$(cut -d'|' -f3 <<<"$myrow")")
if [ -z "$myroles" ]; then
  ko "@$LOGIN n'est pas dans EQUIPE.md sur main : faites d'abord votre inscription (README 0.3)"
else
  ok "Vous êtes : $(for r in $myroles; do label "$r"; done | paste -sd',' | sed 's/,/, /g')"
fi
declare -A owner
while IFS='|' read -r _ l role _; do
  for r in $(roles_of "$role"); do owner[$r]=$(tr -d ' ' <<<"$l"); done
done < <(grep -E '^\|[[:space:]]*@' <<<"$equipe" | grep -v '@LOGIN_')

# --- 2. La PR du contrat ------------------------------------------------------------
echo -e "\n${B}2. PR du contrat${N}"
prs=$(gh pr list -R "$REPO" --state open -L 50 --json number,headRefName,files \
  --jq '.[] | select([.files[].path] | index("docs/CONTRAT.md")) | "\(.number) \(.headRefName)"' 2>/dev/null || true)
if [ -z "$prs" ]; then
  merged=$(git show origin/main:docs/CONTRAT.md 2>/dev/null | grep -m1 'Validé par' || true)
  if [ -n "$merged" ] && ! grep -q '☐' <<<"$merged"; then
    ok "Contrat déjà validé et mergé sur main : passez à la séquence 1"; exit 0
  fi
  ko "Aucune PR ouverte ne modifie docs/CONTRAT.md"
  hint "une seule personne l'ouvre, après l'issue « 📜 Contrat d'interface » (README 0.4, étapes 1 et 2)"
  exit 1
fi
[ "$(wc -l <<<"$prs")" -eq 1 ] || warn "Plusieurs PR modifient le contrat : $(cut -d' ' -f1 <<<"$prs" | sed 's/^/#/' | paste -sd' ') ; gardez-en une, fermez les autres"
read -r pr br <<<"$(head -1 <<<"$prs")"
ok "PR #$pr, branche $br"

# --- 3. Votre branche locale --------------------------------------------------------
echo -e "\n${B}3. Votre copie locale${N}"
cur=$(git branch --show-current)
onbranch=1
if [ "$cur" != "$br" ]; then
  onbranch=0
  warn "Vous êtes sur « $cur », pas sur la branche de la PR"
  hint "git fetch origin && git switch $br && git pull"
else
  ok "Sur la branche $br"
  behind=$(git rev-list --count "HEAD..origin/$br" 2>/dev/null || echo 0)
  ahead=$(git rev-list --count "origin/$br..HEAD" 2>/dev/null || echo 0)
  [ "$behind" -eq 0 ] || { ko "$behind commit(s) de vos coéquipiers à récupérer"; hint "git pull   (avant de cocher, sinon conflit)"; }
  [ "$ahead" -eq 0 ] || warn "$ahead commit(s) pas encore poussé(s) : git push"
fi

# --- 4. Les cases -------------------------------------------------------------------
echo -e "\n${B}4. Cases « Validé par »${N}"
remote=$(git show "origin/$br:docs/CONTRAT.md" 2>/dev/null | grep -m1 'Validé par' || true)
if [ -z "$remote" ]; then
  ko "La ligne « Validé par » a disparu du contrat de la PR : remettez-la"
  hint "> Validé par : API ☐ · Worker ☐ · Plateforme ☐ · CI & Ops ☐"
fi
echo "     PR #$pr : ${remote#*: }"
missing=""
for r in api worker infra ops; do
  [ "$(box "$remote" "$r")" = "☑" ] && continue
  missing+="$(label "$r") (${owner[$r]:-personne})"$'\n'
done
mine_todo=""; undo=0
local_line=$( [ "$onbranch" = 1 ] && grep -m1 'Validé par' docs/CONTRAT.md || true)
for r in $myroles; do
  if [ "$(box "$remote" "$r")" = "☑" ]; then
    ok "Votre case $(label "$r") est cochée sur la PR"
  elif [ "$onbranch" = 1 ] && [ "$(box "$local_line" "$r")" = "☑" ]; then
    warn "Votre case $(label "$r") est cochée chez vous, mais pas encore commitée ou poussée"
    mine_todo+="$r "
  else
    ko "Votre case $(label "$r") n'est pas cochée"
    mine_todo+="$r "
  fi
done
# Cases des autres cochées chez vous : chacun coche la sienne
if [ "$onbranch" = 1 ]; then
  for r in api worker infra ops; do
    grep -qx "$r" <<<"$myroles" && continue
    [ "$(box "$local_line" "$r")" = "☑" ] && [ "$(box "$remote" "$r")" != "☑" ] &&
      { ko "Vous avez coché la case $(label "$r") de ${owner[$r]:-quelqu'un d'autre} : chacun coche la sienne"; undo=1; }
  done
fi

# --- 5. Commits de la PR ------------------------------------------------------------
echo -e "\n${B}5. Commits de la PR${N}"
re='^(feat|fix|docs|test|refactor|chore|ci|perf)\((api|worker|infra|ci|ops|docs|team)\)!?: .{3,}'
bad=$(git log --no-merges --format='%h %an : %s' "origin/main..origin/$br" 2>/dev/null \
      | while read -r h rest; do s=$(git log -1 --format=%s "$h"); grep -Eq "$re" <<<"$s" || echo "$h $rest"; done)
if [ -n "$bad" ]; then
  ko "Commits non conformes (souvent « Update CONTRAT.md », fait depuis le site) :"
  sed 's/^/       /' <<<"$bad"
  hint "à renommer par UNE personne, sur la branche $br à jour, quand personne d'autre n'y pousse :"
  hint "git rebase -i origin/main   → « reword » sur ces lignes → docs(docs): validate contract for <rôle>"
  hint "git push --force-with-lease  (puis les autres, sur cette branche : git pull --rebase)"
else
  ok "Tous les commits sont au format type(scope): message"
fi

# --- Prochaine étape ----------------------------------------------------------------
echo -e "\n${B}Prochaine étape${N}"
if [ -n "$mine_todo" ]; then
  [ "$undo" = 0 ] || echo "  git checkout -- docs/CONTRAT.md     # annule vos modifications locales du contrat"
  [ "$onbranch" = 1 ] || echo "  git fetch origin && git switch $br && git pull"
  [ "${behind:-0}" -eq 0 ] || echo "  git pull"
  names=""; seds=""
  for r in $mine_todo; do
    seds+=" -e 's/$(sedkey "$r") ☐/$(sedkey "$r") ☑/'"; names+="${names:+ and }$(label "$r")"
  done
  echo "  sed -i$seds docs/CONTRAT.md"
  echo "  git add docs/CONTRAT.md && git commit -m \"docs(docs): validate contract for $names\" && git push"
  echo "puis relancez : $0"
elif [ "$errors" -gt 0 ]; then
  echo "Corrigez les ❌ ci-dessus, puis relancez : $0"
elif [ -n "$missing" ]; then
  echo "Votre part est faite. Il manque encore : $(grep . <<<"$missing" | paste -sd',' | sed 's/,/, /g')"
else
  echo -e "${G}Les 4 rôles ont validé.${N} Un coéquipier qui n'a pas ouvert la PR l'approuve en disant ce qui a été relu,"
  echo "puis la merge : gh pr review $pr --approve --body \"…\" && gh pr merge $pr --merge --delete-branch"
fi
[ "$errors" -eq 0 ]
