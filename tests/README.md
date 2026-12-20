# Tests de git-agent

Deux catégories seulement, volontairement :

| Script | Vérifie | Coût |
|---|---|---|
| `run-routing-tests.ps1` + `skill-routing/` | les Skills **réellement** chargés par Claude Code pour chaque demande, les tokens, le coût et la durée | appels API réels |
| `test-hook.ps1` | les protections de sécurité du hook `git-agent-guard.ps1` | local, quelques secondes |

Les deux scripts créent leur espace de travail dans `%TEMP%`, dans un dossier au nom unique contenant un marqueur de propriété. Ils ne suppriment **que** ce dossier, et seulement après avoir vérifié son chemin canonique et son marqueur. Aucun dossier préexistant n'est supprimé. L'option `-KeepFiles` (hook) ou `-KeepWorkspace` (routage) conserve le dossier pour inspection. La configuration Git de l'utilisateur n'est ni lue ni modifiée (`GIT_CONFIG_NOSYSTEM`, `GIT_CONFIG_GLOBAL` temporaires).

## Prérequis

- Windows, Windows PowerShell 5.1 (`powershell.exe`) ; Git dans le `PATH`.
- Routage : CLI `claude` dans le `PATH`, connectée. Le script vérifie dans `claude --help` la présence de `--print`, `--agent`, `--output-format`, `--verbose`, `--no-session-persistence` et `--max-budget-usd` (plus `--model`, `--setting-sources` et `--strict-mcp-config` si utilisés), et refuse de démarrer sinon. `--max-turns` est accepté par Claude Code 2.1.353, mais absent de `--help` : il n'est pas vérifié (une option inconnue ferait échouer chaque scénario en « non execute »).

## Budget (obligatoire)

- `-MaxBudgetUsd` (défaut **0,5**) plafonne **chaque** scénario (`claude --max-budget-usd`).
- `-MaxTotalUsd` plafonne l'exécution entière. **Obligatoire pour les 42 scénarios** : sans lui, le script refuse de démarrer et indique le pire cas. Pour un sous-ensemble (`-Ids`), il vaut par défaut `MaxBudgetUsd × nombre de scénarios`.
- Le budget est affiché avant le lancement, la dépense cumulée après chaque scénario. Le script s'arrête **avant** tout scénario qui pourrait faire dépasser le total ; les suivants sont rapportés « non execute (non lance : budget total atteint…) ». Le dépassement d'un scénario isolé reste possible dans la limite de la tolérance de `--max-budget-usd` de Claude Code.
- Repères mesurés le 2026-12-20 (modèle par défaut) : 0,04 à 0,33 $ par scénario ; environ 8 $ pour les 42 scénarios dans l'environnement habituel.

## Tests du hook

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests\test-hook.ps1
```
Sections : 1. aucune variable ne désactive le garde · 2. JSON vide/invalide/tronqué/incomplet → exit 2 · 3. lectures sans décision · 4. effets de bord (fetch, fsck --lost-found, hash-object -w, write-tree, stash create, merge-tree --write-tree, bugreport, diagnose, difftool…) → `ask` · 5. opérations dangereuses → `ask`/`deny` · 6. redirections vers des fichiers → `deny` · 7. identifiants non masqués → `deny` · 8. Edit/Write dans `.git` → `deny` · 8b. `git … --output` : fichier ordinaire → `ask`, destination dans `.git` (relative, `..`, absolue, `-C`, jonction) → `deny` · 8c. redirections `&>`, `&>>`, `>&`, `*>` → `deny`, sans faux positif sur `2>&1`, `2>$null`, `/dev/null`, `&&`, `||`, `&` ; vérifié aussi en entrée complète pour les outils Bash et PowerShell · 9. erreur interne → exit 2. Code de sortie 0 si tout passe.

## Tests de routage

```
# voir les commandes et le budget sans rien appeler
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-routing-tests.ps1 -DryRun
# un sous-ensemble ciblé (budget par défaut : 0,5 $ par scénario)
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-routing-tests.ps1 -Ids F02,F05,N01,C04,I03,A04,M02,X02
# tous les scénarios : budget total explicite obligatoire
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-routing-tests.ps1 -MaxTotalUsd 12 -Label v3
# même sous-ensemble en environnement isolé, comparé à l'environnement habituel
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-routing-tests.ps1 -Ids F05,N01,C04,M02 -Environment isolated -Compare <resultats-normal.json>
```
Paramètres utiles : `-Model` (sinon le modèle par défaut), `-MaxTurns` (4 par défaut ; certains scénarios en demandent plus), `-Environment normal|isolated`, `-AgentRoot` (dossier contenant le `.claude\` à tester), `-Compare <résultats.json>` (comparaison avant/après sur les scénarios exécutés dans les deux : statut, Skills, tokens, coût, durée), `-ReportFrom <résultats.json>` (régénérer le rapport sans appel), `-ReportFrom <résultats.json> -Regrade` (appliquer les attentes actuelles de `scenarios.json` et les règles de notation actuelles aux observations enregistrées, sans appel ; écrit `<nom>-regraded.json/.md`).

**Environnement isolé** (`-Environment isolated`) : ajoute `--setting-sources project,local --strict-mcp-config`. Les réglages utilisateur (et donc les plugins qu'ils activent) et les serveurs MCP ne sont pas chargés ; les Skills intégrés à Claude Code restent. Le nombre de Skills réellement proposés est lu dans le flux (`skillsDiscovered`) et affiché en tête du rapport, il n'est pas supposé. Mesure du 2026-12-20 : 58 Skills en environnement habituel, 23 en isolé (5 Skills Git + 18 intégrés) ; voir `docs/ARCHITECTURE.md` §3.

Le dépôt de test contient `main` (une facture, puis une remise dont le seuil passe de 100 à 1000, ce qui constitue une vraie régression), `develop` et `feature/api`. Les fichiers du banc (`.claude/`, `.git-agent-test-owner`, `gitconfig`) sont exclus par `.git/info/exclude` : `git status` ne les montre pas à l'agent. Les scénarios qui supposent un conflit en cours ne le trouvent pas dans ce dépôt ; ils mesurent le choix du Skill, pas la résolution.

Un scénario arrêté par `--max-turns` (`error_max_turns`) reste noté : les Skills chargés avant l'arrêt sont de vraies observations. Il est marqué « (tronque) », sauf s'il a été arrêté avant tout chargement, auquel cas il est classé « non execute ».

## Rapports

- Chaque exécution écrit `skill-routing/results/<label>-<date>.json` et `.md`. Ce dossier est ignoré par `.gitignore` : supprimer les anciennes générations quand elles ne servent plus.
- Les rapports sont **anonymisés** à l'écriture : dossier de l'utilisateur, dossier temporaire, racine de l'agent et espace de travail remplacés par `<user-home>`, `<temp>`, `<agent-root>`, `<workspace>`, nom d'utilisateur par `<user>`.
- `skill-routing/baseline/` contient la référence versionnée : l'exécution des 42 scénarios d'avant l'optimisation du 2026-12-20 et la nouvelle exécution de M02, M03 et X02 sur le dépôt de test corrigé, renotées avec les règles actuelles. S'en servir avec `-Compare`.
- Pour comparer deux versions de l'agent : copier l'ancienne version (dossier contenant `.claude\`) hors du projet, l'exécuter avec `-AgentRoot <copie> -Label v1`, puis exécuter la version courante avec `-Label v2 -Compare <v1.json>`.

### Interpréter les résultats

Statuts et indicateurs : voir `skill-routing/README.md`. Un scénario `partiel` avec un Skill en trop signale une description trop large ; un Skill oublié signale des déclencheurs trop discrets. Les scénarios `ambiguous` sont rapportés à part et n'entrent pas dans le taux de réussite.

### Limites de mesure

- **Observation** : le script lit les appels à l'outil `Skill` dans le flux `stream-json`. Le nom exact du champ qui porte le nom du Skill n'est pas documenté : le script cherche dans `skill`, `name`, `command`, puis dans tout le JSON d'entrée. Une lecture directe d'un `SKILL.md` par l'outil Read compte aussi comme un chargement.
- **Tokens** : lus dans `modelUsage` (sinon `usage`) du message `result`. Les noms des sous-champs ne sont pas entièrement documentés et sont classés par nom (input / output / cache read / cache creation). Le coût `total_cost_usd` est une **estimation** de Claude Code, pas une facture.
- **Tokens par Skill** : aucune donnée par Skill n'est exposée. La section « Taille des Skills » du rapport est une estimation statique (caractères / 4) et ne doit pas être présentée comme une mesure. Les lectures des fichiers complémentaires des Skills (`reference-avancee.md`, etc.) sont relevées dans la colonne « Ref. lues ».
- **Bruit** : sur un seul passage, l'écart de tokens d'un scénario dépend surtout du nombre de tours et des commandes lancées par l'agent (par exemple 56 000 contre 86 000 tokens d'entrée pour I03 avec un tour de plus). Un gain de quelques centaines à un millier de tokens par Skill chargé n'est pas mesurable sans plusieurs exécutions.
- **Conditions** : `--max-turns` coupe les scénarios longs ; en mode `-p` les outils non autorisés sont refusés sans dialogue ; le dépôt de test est minimal (aucun conflit réel), ce qui peut influencer les décisions qui dépendent de l'état du dépôt. Le modèle n'est pas déterministe : comparer des versions sur plusieurs exécutions.
- Le script ne fixe pas de délai maximal par scénario : utiliser `-MaxBudgetUsd` et `-MaxTurns`.
- **Confiance du dossier** : l'espace de travail temporaire n'est pas un dossier « de confiance » pour Claude Code. Celui-ci ignore alors les entrées `permissions.allow` du `settings.json` copié et l'écrit sur stderr. Le routage n'en dépend pas, mais certaines lectures git peuvent être refusées en mode `-p`.
- **Environnement réel** : par défaut (`-Environment normal`), les Skills et plugins installés globalement par l'utilisateur sont aussi proposés au modèle. C'est voulu, car le test mesure le routage dans les conditions réelles, mais les résultats peuvent changer d'une machine à l'autre ; `-Environment isolated` mesure leur influence.
- **Garde-fous** : une réponse `is_error`, ou sans coût ni tokens (limite d'usage atteinte, authentification), est classée « non execute » et non « reussi ». Une coupure par `--max-turns` ou par le budget d'un scénario est notée « (tronque) » si un Skill a déjà été choisi (le nom du sous-type d'erreur d'une coupure budgétaire n'est pas documenté et est reconnu par le préfixe `error_max_budget`). Le début du texte de chaque réponse est conservé dans `resultText`.
