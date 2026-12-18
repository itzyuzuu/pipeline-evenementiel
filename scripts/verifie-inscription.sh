#!/usr/bin/env bash
# Séquence 0.3 : vérifie VOTRE PR d'inscription avant (et après) de l'ouvrir.
# Ce script ne modifie rien : il relit vos fichiers, vos commits et votre PR, signale ce qui
# ferait échouer le check `hygiene`, et affiche la prochaine commande à taper.
# Vous faites vous-même chaque étape (README 0.3) ; lancez-le autant de fois que nécessaire :
#   ./scripts/verifie-inscription.sh
# Login détecté avec `gh api user` ; sinon : LOGIN=<votre-login> ./scripts/verifie-inscription.sh
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

if [ -t 1 ]; then G="\033[32m"; R="\033[31m"; Y="\033[33m"; B="\033[1m"; N="\033[0m"
else G=""; R=""; Y=""; B=""; N=""; fi
errors=0
ok() { echo -e "  ${G}✅${N} $*"; }
ko() { echo -e "  ${R}❌${N} $*"; errors=$((errors + 1)); }
warn() { echo -e "  ${Y}⚠️${N}  $*"; }
hint() { echo "     ↳ $*"; }
lower() { tr '[:upper:]' '[:lower:]'; }

LOGIN=${LOGIN:-$(gh api user -q .login 2>/dev/null || true)}
if [ -z "$LOGIN" ]; then
  echo "Login GitHub introuvable : relancez avec LOGIN=<votre-login> $0"; exit 2
fi
REPO=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true)
git fetch -q origin 2>/dev/null || warn "git fetch impossible : comparaison avec un origin/main peut-être ancien"
branch=$(git branch --show-current)
echo -e "${B}Inscription de @$LOGIN${N} (branche ${branch:-?}, dépôt ${REPO:-?})"

# --- 1. La branche ------------------------------------------------------------------
echo -e "\n${B}1. Branche${N}"
if [ "$branch" = main ]; then
  ko "Vous êtes sur main : travaillez sur votre branche"
  hint "git switch -c chore/team-$LOGIN   (vos modifications non commitées vous suivent)"
else
  ok "Branche $branch"
fi
if ! git merge-base --is-ancestor origin/main HEAD 2>/dev/null; then
  warn "Votre branche ne part pas du dernier main (des PR ont été mergées depuis)"
  hint "pas grave si vous ne touchez qu'à votre bloc ; en cas de conflit : git pull --rebase origin main"
fi
# Partie de la branche d'un coéquipier ? (ses commits seraient dans votre PR)
others=$(git log --format='%an <%ae>' origin/main..HEAD 2>/dev/null | sort -u | wc -l)
[ "$others" -le 1 ] || warn "Votre branche contient des commits de plusieurs auteurs : est-elle partie de la branche d'un coéquipier ?"

# --- 2. Les fichiers ----------------------------------------------------------------
echo -e "\n${B}2. Fichiers${N}"
row=$(grep -Ei "^\|[[:space:]]*@$LOGIN[[:space:]]*\|" EQUIPE.md || true)
role=""
if [ -z "$row" ]; then
  ko "EQUIPE.md : aucune ligne avec @$LOGIN dans la 1re colonne"
  grep -i -- "$LOGIN" EQUIPE.md | sed 's/^/       trouvé : /' || true
  grep -Eiq "^[[:space:]]*@$LOGIN[[:space:]]*\|" EQUIPE.md && hint "la ligne doit commencer par « | » : | @$LOGIN | <rôle> | Prénom Nom |"
  hint "dans le tableau de VOTRE rôle : | @LOGIN_API | API | <nom prénom> |  →  | @$LOGIN | API | Prénom Nom |"
  hint "login exact avec le @ (pas votre prénom, pas @${LOGIN}_API)"
else
  role=$(cut -d'|' -f3 <<<"$row" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  name=$(cut -d'|' -f4 <<<"$row")
  ok "EQUIPE.md : $(sed 's/[[:space:]]*$//' <<<"$row")"
  if grep -q '[<>]' <<<"$name"; then ko "EQUIPE.md : retirez les chevrons < > autour de votre nom"; fi
  [ -n "$role" ] || ko "EQUIPE.md : la colonne Rôle(s) est vide"
fi
[ "$(grep -Eic "^\|[[:space:]]*@$LOGIN[[:space:]]*\|" EQUIPE.md)" -le 1 ] ||
  ko "EQUIPE.md : @$LOGIN apparaît sur plusieurs lignes (équipe de 3 : une seule ligne « Plateforme, CI & Ops »)"

# Placeholders de vos rôles dans CODEOWNERS
codeowners=$(grep -Ev '^[[:space:]]*(#|$)' .github/CODEOWNERS)
r=$(lower <<<"$role")
phs=$(grep -q api <<<"$r" && echo LOGIN_API; grep -q worker <<<"$r" && echo LOGIN_WORKER
      grep -Eq 'plateforme|infra' <<<"$r" && echo LOGIN_INFRA; grep -q ops <<<"$r" && echo LOGIN_OPS)
if ! grep -Eqi "(^|[[:space:]])@$LOGIN([[:space:]]|$)" <<<"$codeowners"; then
  ko ".github/CODEOWNERS : @$LOGIN n'y est pas"
  hint "remplacez TOUT le jeton de votre rôle : /api/   @LOGIN_API  →  /api/   @$LOGIN"
else
  ok ".github/CODEOWNERS : @$LOGIN présent"
fi
for ph in $phs; do
  left=$(grep -E "@$ph([^A-Za-z0-9_]|$)" <<<"$codeowners" || true)
  [ -z "$left" ] || { ko ".github/CODEOWNERS : votre placeholder @$ph reste"; hint "$(tr '\n' ';' <<<"$left") → @$LOGIN"; }
done
bad_owner=$(grep -Eio "@${LOGIN}_[A-Za-z]+|@LOGIN_[A-Z]+_?${LOGIN}" <<<"$codeowners" || true)
[ -z "$bad_owner" ] || ko ".github/CODEOWNERS : « $bad_owner » n'est pas un login (tout le jeton @LOGIN_… est remplacé)"
if grep -qi ops <<<"$r" && grep -Eqi 'plateforme|infra' <<<"$r" && grep -q '@LOGIN_OPS' EQUIPE.md; then
  ko "EQUIPE.md : équipe de 3, supprimez le tableau CI & Ops (titre compris), vous l'avez dans votre ligne Plateforme"
fi

# Fiche
fiche=$(ls equipe/ 2>/dev/null | grep -ix -- "$LOGIN.md" || true)
if [ -z "$fiche" ]; then
  ko "Fiche equipe/$LOGIN.md absente (nom du fichier = votre login exact)"
  hint "cp equipe/_exemple.md equipe/$LOGIN.md   puis complétez-la"
elif cmp -s "equipe/$fiche" equipe/_exemple.md; then
  ko "equipe/$fiche est une copie de l'exemple : complétez-la"
else
  ok "Fiche equipe/$fiche"
fi

# Ce qui part dans la PR : commits de la branche + fichiers déjà ajoutés (git add)
inpr=$( { git diff --name-only --diff-filter=d origin/main...HEAD; git diff --name-only --diff-filter=d --cached; } 2>/dev/null | sort -u)
allowed="^(EQUIPE\.md|\.github/CODEOWNERS|equipe/$LOGIN\.md)$"
extra=$(grep -Eiv "$allowed" <<<"$inpr" | grep . || true)
if [ -n "$extra" ]; then
  ko "Fichiers en trop dans votre PR (souvent un « git add -A ») :"
  sed 's/^/       /' <<<"$extra"
  hint "git rm --cached -- <fichier>   (le fichier reste sur votre disque), puis commit"
fi
# Aucun coéquipier effacé (par rapport au point de départ de la branche, pas au main actuel)
base=$(git merge-base origin/main HEAD 2>/dev/null || echo origin/main)
while read -r st old new; do
  f=$(basename "$old" .md)
  [ "$(lower <<<"$f")" = "$(lower <<<"$LOGIN")" ] || [ "$f" = _exemple ] ||
    ko "La fiche d'un coéquipier est $([ "${st:0:1}" = D ] && echo supprimée || echo "renommée en $new") : $old (git checkout origin/main -- $old)"
done < <(git diff --name-status -M "$base" -- equipe/ | grep -E '^(D|R)' || true)
gone=$( { git diff "$base" -- EQUIPE.md | grep -E '^-\|'; git diff "$base" -- .github/CODEOWNERS | grep -E '^-[^-#]'; } \
        | grep -Eo '@[A-Za-z0-9-]+' | grep -v '^@LOGIN' | sort -u || true)
for l in $gone; do
  grep -qi -- "$l" EQUIPE.md || ko "$l a disparu de EQUIPE.md ou CODEOWNERS : gardez les lignes de vos coéquipiers"
done

# --- 3. Commits ---------------------------------------------------------------------
echo -e "\n${B}3. Commits${N}"
re='^(feat|fix|docs|test|refactor|chore|ci|perf)\((api|worker|infra|ci|ops|docs|team)\)!?: .{3,}'
msg="chore(team): add $LOGIN as ${role:-<rôle>}"
commits=$(git log --no-merges --format='%s' origin/main..HEAD 2>/dev/null || true)
pending=$(git status --porcelain -- EQUIPE.md .github/CODEOWNERS equipe/ | grep -v '^??' | grep -v '^ ' || true)
unstaged=$(git status --porcelain -- EQUIPE.md .github/CODEOWNERS "equipe/$LOGIN.md" | grep -E '^(.[MD]|\?\?)' || true)
if [ -z "$commits" ]; then
  warn "Aucun commit sur la branche pour l'instant"
else
  bad=$(grep -Ev "$re" <<<"$commits" || true)
  if [ -n "$bad" ]; then
    ko "Commits non conformes (attendu : type(scope): message) :"
    sed 's/^/       /' <<<"$bad"
    hint "regroupez la branche en un seul commit : git reset --soft origin/main && git commit -m \"$msg\""
  else
    ok "$(wc -l <<<"$commits") commit(s) au format type(scope): message"
  fi
fi
[ -z "$unstaged" ] || warn "Modifications pas encore ajoutées : $(awk '{print $2}' <<<"$unstaged" | tr '\n' ' ')"

# --- 4. La PR -----------------------------------------------------------------------
echo -e "\n${B}4. Pull Request${N}"
team_issue=""
if [ -n "$REPO" ]; then
  team_issue=$(gh issue list -R "$REPO" --state all -L 200 --json number,title \
    --jq '[.[] | select(.title | test("onstituer"))] | min_by(.number) | .number // empty' 2>/dev/null || true)
fi
if [ -z "$team_issue" ]; then
  warn "Issue « Constituer l'équipe » introuvable : le rôle CI & Ops la crée (README 0.1, étape 4)"
  team_issue="<numéro de l'issue Constituer l'équipe>"
else
  ok "Issue « Constituer l'équipe » : #$team_issue (c'est elle que la PR référence)"
fi
pushed=$(git rev-parse -q --verify "origin/$branch" 2>/dev/null || true)
pr=""
[ -n "$REPO" ] && [ -n "$branch" ] && pr=$(gh pr list -R "$REPO" --head "$branch" --state open --json number -q '.[0].number' 2>/dev/null || true)
if [ -n "$pr" ]; then
  body=$(gh pr view "$pr" -R "$REPO" --json body -q .body | perl -0pe 's/<!--.*?-->//gs')
  refs=$(grep -Eio '(close[sd]?|fix(e[sd])?|resolve[sd]?|refs?) #[0-9]+' <<<"$body" | grep -Eo '[0-9]+$' | sort -u || true)
  if [ -z "$refs" ]; then
    ko "PR #$pr : pas de « Refs #$team_issue » dans la description"; hint "gh pr edit $pr --body \"Refs #$team_issue\""
  elif grep -qx "$pr" <<<"$refs"; then
    ko "PR #$pr : « #$pr » est la PR elle-même, pas l'issue"; hint "gh pr edit $pr --body \"Refs #$team_issue\""
  elif grep -Eqi "close[sd]? #$team_issue|fix(e[sd])? #$team_issue|resolve[sd]? #$team_issue" <<<"$body"; then
    ko "PR #$pr : « Closes » fermerait l'issue d'équipe dès le premier merge : utilisez « Refs »"
    hint "gh pr edit $pr --body \"Refs #$team_issue\""
  else
    ok "PR #$pr : $(grep -Eio '(refs?|close[sd]?) #[0-9]+' <<<"$body" | head -1)"
  fi
  [ "$pushed" = "$(git rev-parse HEAD)" ] || warn "Des commits locaux ne sont pas encore poussés : git push"
fi

# --- Prochaine étape ----------------------------------------------------------------
echo -e "\n${B}Prochaine étape${N}"
if [ "$errors" -gt 0 ]; then
  echo "Corrigez les ❌ ci-dessus, puis relancez : $0"
elif [ -z "$commits" ] || [ -n "$unstaged$pending" ]; then
  echo "  git add EQUIPE.md .github/CODEOWNERS equipe/$LOGIN.md"
  echo "  git status        # seuls ces 3 fichiers doivent être « to be committed »"
  echo "  git commit -m \"$msg\""
  echo "puis relancez : $0"
elif [ "$pushed" != "$(git rev-parse HEAD)" ]; then
  echo "  git push -u origin HEAD"
  [ -n "$pr" ] || echo "  gh pr create --title \"$msg\" --body \"Refs #$team_issue\""
elif [ -z "$pr" ]; then
  echo "  gh pr create --title \"$msg\" --body \"Refs #$team_issue\""
else
  echo -e "${G}Tout est bon.${N} Demandez une review à un coéquipier : gh pr edit $pr --add-reviewer <login>"
  echo "Le check hygiene de la PR doit être vert : gh pr checks $pr"
fi
[ "$errors" -eq 0 ]
