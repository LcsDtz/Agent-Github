# git-agent

> 🎯 **Pourquoi cet agent ?** Un conflit mal résolu ou une commande mal choisie (reset, force push) peut effacer le travail de quelqu'un. Cet agent aide à intégrer et à récupérer un dépôt en préservant le travail existant.
>
> Présenté sur mon [portfolio](https://lucas-dentz-portfolio.vercel.app).

Agent Claude Code spécialisé Git : il analyse le dépôt réel, comprend l'historique et l'intention des modifications, résout les conflits, prépare et exécute les intégrations, et récupère un dépôt après une erreur, en préservant le travail existant. Il analyse par défaut et ne modifie rien sans confirmation explicite.

## Fonctionnalités

- **Conflits** : contenu, add/add, modify/delete, rename/rename, binaires, configuration, lockfiles, migrations, refactorisations, signatures, conflits sémantiques ; ours/theirs selon l'opération ; vérification après résolution.
- **Analyse** : commits, comparaison de branches (`..` vs `...`), historique d'un fichier ou d'une ligne, origine d'une régression (`bisect`), revue d'historique (secrets, fichiers générés, migrations), rapport de PR.
- **Intégration** : merge, rebase (y compris interactif sans éditeur), cherry-pick, revert (y compris d'un merge), backport, push `--force-with-lease`.
- **Récupération** : reflog, fsck, branche/commit/stash perdus, reset, rebase ou merge ratés, staging incorrect.
- **Sécurité** : modes Analyse / Préparation / Exécution, hook de garde, masquage des identifiants.

## Contenu

| Élément | Rôle |
|---|---|
| `.claude/agents/git-agent.md` | agent principal (routage des Skills, modes, sécurité) |
| `.claude/skills/git-*/SKILL.md` | 5 Skills chargés à la demande |
| `.claude/hooks/git-agent-guard.ps1` | garde PreToolUse (Bash, PowerShell, Edit, Write) |
| `.claude/settings.json` | permissions et déclaration du hook |
| `docs/` | architecture et sécurité |
| `tests/` | tests de routage réels et tests du hook |

### Les cinq Skills

| Skill | Chargé pour |
|---|---|
| `git-fundamentals` | expliquer une commande ou un concept, interpréter un message, inspecter un dépôt inhabituel |
| `git-conflicts` | un conflit présent (merge, rebase, cherry-pick, revert, stash) ou une résolution à relire |
| `git-integration` | préparer/exécuter merge, rebase, cherry-pick, revert, backport, push |
| `git-analysis` | comprendre ce qui a changé : commits, branches, historique, régression, revue, PR |
| `git-recovery` | quelque chose est perdu ou une opération ratée doit être défaite |

L'agent ne charge **aucun** Skill pour une réponse courte, **un seul** par défaut, et un second seulement à l'étape qui l'exige (ex. analyse puis revert). Chaque `SKILL.md` ne contient que les cas courants ; les cas avancés ou rares (bisect, rebase interactif, backport, lockfiles, migrations, LFS, procédures de récupération rares…) sont dans un fichier complémentaire du même dossier, lu seulement si nécessaire. L'agent n'inspecte le dépôt que si la question l'exige et proportionne sa réponse à la complexité du problème.

## Installation

Prérequis : Windows avec Windows PowerShell 5.1 (`powershell.exe`), Git, Claude Code **≥ 2.1.295** (réglage `onFailure` du hook ; développé avec la 2.1.353).

- **Dans ce dossier** : ouvrir Claude Code dans `git-agent/`. L'agent, les Skills, les permissions et le hook sont actifs pour ce projet.
- **Dans un autre projet** : copier `.claude/agents/git-agent.md`, `.claude/skills/git-*`, `.claude/hooks/git-agent-guard.ps1` dans le `.claude/` du projet et fusionner `settings.json` (blocs `permissions` et `hooks`).
- **Globalement** (après validation) : copier l'agent et les Skills dans `%USERPROFILE%\.claude\agents` et `%USERPROFILE%\.claude\skills`, le hook dans `%USERPROFILE%\.claude\hooks`, et déclarer le hook dans `%USERPROFILE%\.claude\settings.json` en remplaçant `${CLAUDE_PROJECT_DIR}/.claude/hooks/…` par le chemin absolu du script. Rien n'est copié automatiquement.

Linux/macOS : non pris en charge en l'état (voir `docs/SECURITY.md` §8).

## Utilisation

- Session dédiée (recommandé pour exécuter des opérations, dialogue possible à chaque confirmation) : `claude --agent git-agent`
- Depuis une session normale : « Utilise git-agent pour … » (l'agent tourne alors en sous-agent : il analyse et prépare, et n'exécute que ce qui est explicitement autorisé dans la demande).

Exemples :
- « Explique-moi la différence entre git fetch et git pull. »
- « J'ai un conflit modify/delete sur src/config.py, aide-moi. »
- « Compare les commits entre main et develop. »
- « Prépare un rebase de ma branche sur develop. »
- « J'ai fait un reset --hard par erreur. »
- « Identifie le commit responsable de cette régression puis prépare son revert. »

Commandes réservées à l'humain (refusées à l'agent) : `reflog expire|delete`, `gc --prune=now`, `prune`, `filter-branch`, `filter-repo`, force push ou suppression distante d'une branche protégée, `push --mirror`, écriture directe dans `.git`. Les exécuter soi-même avec le préfixe `!` dans Claude Code, après sauvegarde.

## Le hook

`git-agent-guard.ps1` classe chaque commande git : lecture (rien), effets de bord (`ask`), destructif ou réservé (`deny`). Il refuse aussi les redirections de sortie de git vers des fichiers, l'affichage d'identifiants non masqués et les écritures dans `.git`. Il bloque (exit 2) toute entrée illisible ou toute erreur interne. Il ne peut pas être désactivé par une variable d'environnement. C'est une analyse textuelle et non une sandbox : voir `docs/SECURITY.md`.

## Documentation

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) : organisation de l'agent, des Skills et du routage.
- [docs/SECURITY.md](docs/SECURITY.md) : modèle de sécurité, ce que le hook couvre et ne couvre pas.

## Tests

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests\test-hook.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-routing-tests.ps1 -DryRun
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-routing-tests.ps1 -Ids F01,C04,M01
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-routing-tests.ps1 -MaxTotalUsd 12
```
Le second script appelle réellement Claude Code (coût API) : 0,5 $ maximum par scénario par défaut, et un budget total explicite (`-MaxTotalUsd`) est obligatoire pour les 42 scénarios. Les rapports générés (`tests/skill-routing/results/`) sont anonymisés et ignorés par `.gitignore`. Détails : `tests/README.md`.

**Coût et environnement** : le contexte de base dépend surtout de ce qui est installé à côté de l'agent (plugins, Skills globaux, serveurs MCP). Mesure du 2026-12-20 : 58 Skills proposés et environ 24 800 tokens d'entrée pour une question sans Skill dans un environnement chargé, contre 23 Skills et 16 700 tokens en environnement isolé (`tests\run-routing-tests.ps1 -Environment isolated`).

## Limites

- Hook heuristique, Windows uniquement ; ne voit pas les commandes construites à l'exécution ni les programmes qui appellent git eux-mêmes.
- En sous-agent, pas de dialogue en cours de tâche.
- Le routage dépend du modèle : il se mesure (`tests/run-routing-tests.ps1`), il ne se garantit pas.
- Les procédures des Skills s'appuient sur Git 2.43 et sur la documentation de Git ; une option récente peut manquer sur une version ancienne (`git <cmd> -h`).
