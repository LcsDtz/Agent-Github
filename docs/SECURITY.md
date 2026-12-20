# Sécurité de git-agent

## 1. Modèle

Trois couches indépendantes, de la plus souple à la plus rigide :

1. **Instructions de l'agent** (`.claude/agents/git-agent.md` §2 et §4) : modes, confirmations, interdits. Elles couvrent tout, mais dépendent du respect des consignes par le modèle.
2. **Permissions Claude Code** (`.claude/settings.json`) : une courte liste `allow` de lectures (`git status`, `log`, `diff`, `show`, `rev-parse`, `merge-base`) et une liste `deny` pour les commandes réservées à l'humain.
3. **Hook `git-agent-guard.ps1`** (PreToolUse sur `Bash`, `PowerShell`, `Edit`, `Write`) : analyse heuristique de chaque commande et de chaque chemin, appliquée même si une règle `allow` ou un mode d'acceptation automatique laisserait passer.

Aucune de ces couches n'est une sandbox : le système de fichiers et Git restent accessibles par d'autres moyens (§7).

## 2. Modes et opérations

| Mode | Autorisé | Exemples |
|---|---|---|
| Analyse (défaut) | aucune écriture : ni working tree, ni index, ni références, ni objets, ni fichiers | `status`, `log`, `show`, `diff`, `blame`, `reflog`, `merge-base`, `rev-parse`, `branch`/`tag` en liste |
| Préparation | effets limités, chacun annoncé et confirmé | `fetch` (refs distantes), `merge-tree --write-tree`, `stash create`, `hash-object -w` (objets), `fsck --lost-found` (fichiers dans `.git/lost-found`), branche de sauvegarde, worktree temporaire |
| Exécution | opérations confirmées une par une | merge, rebase, cherry-pick, revert, reset, checkout/switch, restore, commit, push, édition de fichiers, `--continue`/`--abort`/`--skip` |

Une confirmation ne vaut que pour l'opération confirmée. Tout imprévu (conflit, étape supplémentaire) exige une nouvelle confirmation.

### Décisions du hook (Bash / PowerShell)

| Classe | Exemples | Décision |
|---|---|---|
| Lecture | `status`, `log`, `diff`, `show`, `blame`, `reflog`, `branch -vv`, `config --get user.name`, `fsck` sans option | aucune (flux de permissions normal) |
| Création d'objets | `hash-object -w`, `write-tree`, `commit-tree`, `mktree`, `mktag`, `stash create`, `merge-tree --write-tree` | `ask` |
| Références | `fetch`, `branch <nom>`, `tag`, `update-ref`, `symbolic-ref` (écriture), `notes add` | `ask` |
| Index / working tree / historique | `add`, `restore`, `checkout`, `switch`, `merge`, `rebase`, `cherry-pick`, `revert`, `commit`, `reset`, `stash push/pop/apply`, `clean` | `ask` (préfixe `[DANGER]` pour les formes destructives) |
| Fichiers / programmes externes | `bugreport`, `diagnose`, `format-patch`, `archive -o`, `difftool`, `diff --ext-diff`, `--output=<f>` / `--output <f>` vers un fichier ordinaire | `ask` |
| Commande inconnue, alias shell (`!`), sous-commande dynamique (`git $x`), `-c alias.*`, `-c core.hooksPath`… | | `ask` |
| Destructif irréversible | `reflog expire/delete`, `gc --prune=now/all`, `prune`, `filter-branch`, `filter-repo` | `deny` |
| Branches protégées | force push (`--force`, `-f`, `--force-with-lease`, `+refspec`) ou suppression distante (`--delete`, `:branche`, `--prune`) d'une branche protégée ; `push --mirror` ; `push --all --force` ; force push dont la cible est indéterminable | `deny` |
| Redirection de la sortie de git vers un fichier | `git diff > f`, `>>`, `2> f`, `*> f` (PowerShell), `&> f`, `&>> f`, `>& f` (Bash), `\| Out-File`, `\| Set-Content`, `\| tee`… (`2>$null`, `2>&1`, `>&2`, `> /dev/null`, `&>/dev/null`, `*> $null` restent autorisés ; `&&`, `\|\|` et `&` ne sont pas des redirections) | `deny` |
| Identifiants | `remote -v`, `remote show`, `remote get-url`, `config --list`, `--get-regexp`, clés `remote.*.url`, `url.*`, `credential`, `extraheader`, `token`, `password`, `var -l`, `ls-remote <url>` **sans** masquage (`-replace '…@'` ou `sed …@`) dans la même commande | `deny`, avec la commande masquée à utiliser |
| Écriture directe dans `.git` | `rm -rf .git`, `Remove-Item .git`, `echo x > .git/HEAD`, `Set-Content .git/config` ; `git diff/log/show… --output` dont la destination, résolue comme pour Edit/Write (cwd ou `-C`, `..`, chemin absolu, liens symboliques et jonctions existants, casse ignorée), est dans un dossier `.git` | `deny` |
| Commande encodée / évaluée | `powershell -EncodedCommand …`, `iex "git …"`, `eval` | `ask` |

Branches protégées : `main`, `master`, `develop`, `development`, `dev`, `trunk`, `stable`, `staging`, `prod`, `production`, `release*`, `hotfix*`. La variable `GIT_AGENT_PROTECTED_BRANCHES` (motifs `-like` séparés par des virgules) **ajoute** des motifs ; elle ne peut pas en retirer. Sans refspec, la cible d'un force push est résolue avec `git symbolic-ref HEAD` et `@{push}` dans le répertoire de la commande.

Pourquoi `deny` et non `ask` pour les redirections et les identifiants : la documentation de Claude Code ne précise pas si une décision `ask` d'un hook l'emporte sur une règle `allow` correspondante. Une commande autorisée comme `git diff *` suivie de `> fichier` aurait pu passer sans dialogue. `deny` est appliqué dans tous les cas, et le message indique la forme correcte.

### Edit / Write

Toute écriture dont le chemin, une fois résolu (chemins relatifs via `cwd`, `..`, liens symboliques et jonctions existants sur le chemin), contient un composant `.git` (insensible à la casse) est refusée. `.gitignore`, `.github/`, `.gitattributes` ne sont pas concernés.

## 3. Gestion des erreurs (fail closed)

| Situation | Résultat |
|---|---|
| Entrée vide, JSON invalide ou tronqué, JSON qui n'est pas un objet | exit 2 + message stderr → appel bloqué |
| `tool_name` absent ; `tool_input.command` absent (Bash/PowerShell) ; `tool_input.file_path` absent (Edit/Write) | exit 2 |
| Exception pendant l'analyse | exit 2 (« erreur interne ») |
| Le hook ne démarre pas, plante (code ≠ 0 et ≠ 2) ou dépasse 30 s | bloqué grâce à `"onFailure": "block"` (**Claude Code ≥ 2.1.295** ; sans ce réglage ou sur une version antérieure, Claude Code poursuit l'action) |

Il n'existe **aucune** variable d'environnement ni aucun paramètre permettant de désactiver le hook. L'ancienne variable `GIT_AGENT_GUARD_DISABLE` a été supprimée, et un test vérifie qu'elle est sans effet.

## 4. Stratégies de récupération (rappel)

Avant toute opération risquée : branche de sauvegarde (`git branch sauvegarde/<b>-<date>`), instantané des modifications suivies (`git stash create` + `git update-ref refs/rescue/…`), ou copie complète du dossier (seule sauvegarde qui conserve reflog et stashes). Préférer `reset --keep` à `reset --hard`, `--force-with-lease=<ref>:<sha>` à `--force`, `clean -n` avant `clean -f`, `revert` à toute réécriture d'un historique publié. Procédures détaillées : `.claude/skills/git-recovery/SKILL.md`.

## 5. Réécriture d'historique

Rebase, amend, reset de commits publiés, squash, `filter-*` et force push changent les SHA. Les clones des autres développeurs gardent l'ancien historique, leurs branches dérivées divergent, et des commits peuvent être perdus côté serveur. L'agent ne réécrit qu'une branche personnelle non partagée, après confirmation et sauvegarde. Les réécritures globales (`filter-branch`, `filter-repo`) et les force push sur branche protégée sont réservés à l'humain.

## 6. Secrets et informations sensibles

- Les URL de remotes et la configuration peuvent contenir `https://user:token@…`, `http.extraHeader: Authorization: …`, des `credential.helper`. L'agent masque **dans la commande** (`.claude/agents/git-agent.md` §5) et le hook refuse la forme brute.
- Les secrets trouvés dans un diff ou un fichier ne sont jamais recopiés. Ils sont masqués (`AKIA…XYZ`). Un secret poussé est considéré comme compromis : on le révoque d'abord, puis on nettoie l'historique (par l'humain).
- L'agent n'affiche pas les variables d'environnement.
- Limite : le masquage porte sur les commandes connues. Une sortie de `git log -p` peut contenir un secret commité ; seule la consigne de l'agent le protège alors.

## 7. Coût et évaluation du hook (2026-12-20)

Mesures sur la machine de développement (Windows PowerShell 5.1, moyenne de 5 appels) : démarrage nu de `powershell.exe` 129 ms ; hook sur une commande sans rapport avec Git (`ls -la`) 271 ms ; `git status` 334 ms ; `git push -f origin main` 384 ms (résolution de la branche courante par appel à git) ; `Write` d'un fichier 294 ms.

Simplification évaluée et **écartée** :
- La structure proposée (autoriser les lectures connues, demander confirmation pour les modifications, bloquer l'irréversible et les écritures dans `.git`) est déjà celle du hook. Le réduire en lignes supprimerait des protections précises (cible d'un force push résolue depuis la branche courante, résolution des alias, identifiants, redirections, écritures directes dans `.git`), pas de la complexité inutile.
- Un raccourci pour les commandes ne contenant pas « git » (les seules règles qui ne l'exigent pas sont celles des commandes PowerShell encodées) a été prototypé : 218 ms au lieu de 271, soit environ 50 ms sur des commandes rares pour cet agent, puisque l'essentiel du coût est le démarrage de PowerShell. Gain jugé trop faible pour ajouter un second chemin de validation.

## 8. Limites du hook

- **Analyse textuelle, pas une sandbox.** Le hook ne voit pas les commandes construites à l'exécution (`git $cmd` est mis en `ask`, mais pas une variable qui contient toute la commande), les scripts lancés par la commande (`./deploy.sh`, `npm run x` qui appellent git), les hooks Git du dépôt, les programmes qui utilisent une bibliothèque Git (libgit2, JGit, IDE), ni les alias définis hors du dépôt courant quand `-C` pointe ailleurs.
- **`--output`** : seule la forme exacte est reconnue (Git 2.43 refuse les abréviations comme `--outp=`, vérifié). Une destination construite à l'exécution (`--output=$f`) reste en `ask`, sans vérification du chemin ; une destination relative sans `cwd` connu est traitée comme interne à `.git` (`deny`).
- **Faux positifs assumés.** Le découpage naïf sur `; & |` peut analyser du texte de message de commit comme une commande. Le résultat est alors plus strict, jamais plus permissif.
- **Edit/Write** : seuls `Edit` et `Write` sont surveillés (les champs `file_path` sont documentés). `NotebookEdit` et d'éventuels autres outils d'écriture ne le sont pas. Les noms courts 8.3 (`GIT~1`) et les flux NTFS alternatifs ne sont pas résolus.
- **`git status`** peut rafraîchir le cache de l'index (métadonnées, pas le contenu) ; il reste classé en lecture.
- **Plateforme** : Windows uniquement (Windows PowerShell 5.1, testé à la conception). PowerShell 7 (`pwsh`) n'était pas installé et n'a pas été testé. Linux et macOS ne sont pas pris en charge : `powershell.exe` est introuvable, donc avec `onFailure: block` **tous** les appels Bash/Edit/Write seraient bloqués. Sur ces systèmes, il faut installer `pwsh` et remplacer `"command": "powershell.exe"` par `"pwsh"` (non testé), ou retirer le hook en connaissance de cause.
- La décision `ask` dépend de l'interface : en mode non interactif (`claude -p`), l'appel est refusé faute de dialogue.
