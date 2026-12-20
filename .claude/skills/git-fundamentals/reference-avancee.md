# git-fundamentals — Référence avancée

Complément de `SKILL.md`, à lire seulement quand la situation l'exige : dépôt à particularités (§7), configuration (§8), inspection approfondie d'un dépôt inconnu (§9), dépendance au shell, à l'OS ou à la version de Git (§10). Les numéros de section sont ceux de `SKILL.md`.

## 7. Types de dépôts et fonctionnalités optionnelles

| Fonctionnalité | Détection | Points d'attention |
|---|---|---|
| Dépôt bare | `git rev-parse --is-bare-repository` | pas de working tree : pas de merge/rebase |
| Worktrees | `git worktree list --porcelain` | une branche ne peut être extraite que dans un worktree à la fois ; reflog de HEAD propre à chaque worktree ; refs partagées |
| Sous-modules | `git submodule status --recursive`, fichier `.gitmodules` | le dépôt parent enregistre un **SHA** de sous-module (gitlink, mode 160000) ; un conflit de sous-module se résout en choisissant un SHA ; HEAD détaché normal dans le sous-module |
| Sparse checkout | `git config core.sparseCheckout`, `git sparse-checkout list` | des fichiers suivis peuvent être absents du disque ; ne pas conclure qu'ils sont supprimés |
| Clone superficiel | `git rev-parse --is-shallow-repository` | merge-base, blame, bisect et log incomplets |
| Clone partiel | `git config remote.origin.partialclonefilter` | des objets sont téléchargés à la demande (réseau requis) |
| Git LFS | `.gitattributes` contient `filter=lfs`, `git lfs env` | le dépôt stocke des *pointeurs* ; un conflit porte sur des pointeurs ; nécessite l'outil `git-lfs` |
| Hooks | `git config core.hooksPath`, contenu de `$(git rev-parse --git-path hooks)` | un commit/merge peut exécuter du code ou échouer à cause d'un hook |

Ne jamais présumer qu'une de ces fonctionnalités est utilisée : la détecter.

## 8. Configuration

Portées : système < globale (`~/.gitconfig`) < locale (`.git/config`) < worktree < `-c` en ligne de commande. Les `includeIf` peuvent charger d'autres fichiers.

```
git config --get-regexp '^(merge|pull|rebase|rerere|core|diff|push)\.'
# liste complète : TOUJOURS masquée (URL avec identifiants, tokens, en-têtes) — le hook refuse la forme brute
git config --list --show-origin --show-scope | ForEach-Object { $_ -replace '://[^/@\s]+@', '://***@' -replace '(?i)((token|password|passwd|secret|extraheader|authorization)[^=\s]*[=\s]).*', '$1***' }
```
(`--show-scope` : Git ≥ 2.26. Bash : `| sed -E 's#://[^/@[:space:]]+@#://***@#g'`.)

Clés qui changent le comportement des opérations :
`pull.rebase`, `pull.ff`, `merge.ff`, `merge.conflictStyle` (`merge`, `diff3`, `zdiff3` ≥ 2.35), `rerere.enabled`, `rebase.autoStash`, `rebase.autoSquash`, `rebase.updateRefs` (≥ 2.38), `push.default`, `push.autoSetupRemote`, `core.autocrlf`, `core.eol`, `core.ignoreCase`, `core.hooksPath`, `diff.renames`, `merge.renormalize`, `merge.tool`, `merge.<driver>.driver`, `init.defaultBranch`.

Modifier la configuration exige une confirmation. Pour une seule commande, préférer `git -c clé=valeur <commande>` qui ne modifie aucun fichier.

## 9. Inspection approfondie (dépôt inconnu ou inhabituel)

Complète l'inspection ciblée de l'agent. Exécuter (lecture seule), puis **résumer ce qui a été observé** :

```
git --version
git rev-parse --show-toplevel --git-dir --git-common-dir --is-bare-repository --is-shallow-repository
git status --porcelain=v2 --branch          # branch.oid, branch.head, upstream, ahead/behind
git worktree list
git remote -v | ForEach-Object { $_ -replace '://[^/@\s]+@', '://***@' }     # toujours masqué
git log --oneline --graph --decorate --all -20
```

Détection d'une opération en cours (portable : passe par `--git-path`, fonctionne dans les worktrees) :

| Fichier (`git rev-parse --git-path <x>`) | Opération |
|---|---|
| `MERGE_HEAD` | merge en cours |
| `rebase-merge/` | rebase (backend merge, défaut) en cours |
| `rebase-apply/` | rebase backend apply **ou** `git am` en cours (`rebase-apply/applying` ⇒ am) |
| `CHERRY_PICK_HEAD` | cherry-pick en cours (ou séquence : `sequencer/`) |
| `REVERT_HEAD` | revert en cours |
| `BISECT_LOG` | bisect en cours |

PowerShell : `Test-Path (git rev-parse --git-path MERGE_HEAD)`. Bash : `test -e "$(git rev-parse --git-path MERGE_HEAD)"`. `git status` (sans `--short`) l'indique aussi en clair.

Selon le besoin : `git submodule status`, `git sparse-checkout list`, `git lfs env`, `git config --get merge.tool`, liste des hooks actifs.

## 10. Environnement, shells et portabilité

- **Détection** : OS et shell sont connus par l'environnement de l'agent (variable `$PSVersionTable` en PowerShell, `uname` en Bash). Ne pas supposer Bash sous Windows.
- **Éditeur et pager** : l'agent n'a pas de terminal interactif. Utiliser `git --no-pager …`, `--no-edit` (`git merge --no-edit`, `git commit --no-edit`), `git -c core.editor=true rebase --continue` (Git exécute l'éditeur via un shell ; sous Windows c'est le `sh` de Git for Windows, qui fournit `true` — non vérifié dans ce projet : contrôler le résultat). Les variables `GIT_EDITOR` et `GIT_SEQUENCE_EDITOR`, si elles sont définies, ont priorité sur `-c core.editor`/`-c sequence.editor`. Ne **jamais** lancer `git rebase -i`, `git add -p`, `git mergetool` sans éditeur/séquenceur non interactif (voir `git-integration`).
- **PowerShell 5.1** : rediriger `2>&1` sur `git` transforme chaque ligne de stderr en erreur et rend `$?` faux même en cas de succès ; tester `$LASTEXITCODE` plutôt que `$?`. Git écrit beaucoup de messages normaux sur stderr.
- **Encodage** : `git log` produit de l'UTF-8 ; dans PowerShell 5.1 la console peut l'afficher mal (accents) sans que les données soient corrompues.
- **Fins de ligne** : `core.autocrlf=true` (fréquent sous Windows) peut faire apparaître des fichiers « modifiés » sans changement réel ; vérifier avec `git diff --ignore-cr-at-eol --stat` avant de conclure.
- **Casse** : sur Windows/macOS (`core.ignoreCase=true`), un renommage ne changeant que la casse demande `git mv Ancien ancien`.
- **Commandes Unix** (`grep`, `xargs`, `awk`) : disponibles en Git Bash/Linux/macOS, pas en PowerShell. Fournir l'équivalent (`Select-String`, `ForEach-Object`) ou préférer les options intégrées de Git (`git log --grep`, `git grep`, `--format`).

### Fonctionnalités dépendant de la version (d'après les notes de version de Git)
`git switch`/`git restore` ≥ 2.23 · `git status --porcelain=v2` ≥ 2.11 · `merge.conflictStyle=zdiff3` ≥ 2.35 · `git stash push --staged` ≥ 2.35 · `git log --remerge-diff` ≥ 2.36 · `git merge-tree --write-tree` ≥ 2.38 (`--merge-base` ≥ 2.40) · `rebase --update-refs` ≥ 2.38 · stratégie `ort` par défaut ≥ 2.34 · `--force-if-includes` ≥ 2.30 · `git config get/set/list` ≥ 2.46 · reftable ≥ 2.45. Ce qui est marqué « observé » dans les Skills l'a été avec Git 2.43.0 sous Windows pendant leur conception ; le reste vient de la documentation de Git. Sur une version ancienne, vérifier `git <cmd> -h` avant d'utiliser une option.
