# git-recovery — Procédures rares

Complément de `SKILL.md`, à lire seulement pour la situation concernée. Les numéros de section sont ceux de `SKILL.md` ; ses priorités (§1 : ne rien perdre de plus, diagnostic, sauvegarde, réparation la moins destructrice, confirmation) s'appliquent à tout ce qui suit.

## 3. Objets orphelins en masse

Lister tous les commits inaccessibles avec leur date et leur message (stash ou commit perdu sans trace dans le reflog) :
```
# Bash
git fsck --no-reflogs --unreachable | awk '/commit/ {print $3}' | xargs git log --no-walk --format='%h %cd %s' --date=iso
# PowerShell
git fsck --no-reflogs --unreachable | ForEach-Object { if ($_ -match 'commit ([0-9a-f]+)') { $Matches[1] } } | ForEach-Object { git log --no-walk --format='%h %cd %s' --date=iso $_ }
```
Blobs (contenu indexé puis perdu, sans nom de fichier) : `git fsck --lost-found` (écrit dans `.git/lost-found/other/`, mode Préparation, à annoncer), puis `git show <blob>` pour identifier le contenu.

## 6.7 Cherry-pick incorrect
En cours : `git cherry-pick --abort`. Terminé non poussé : `git reset --keep HEAD~1` (ou `HEAD~n`). Poussé : `git revert`. Cherry-pick qui a résolu un conflit de travers : traiter comme §6.8.

## 6.8 Conflit mal résolu
1. Identifier le commit (merge ou commit rejoué) : `git log --merges`, `git log -S` sur le code fautif.
2. Voir la résolution : `git show --remerge-diff <merge>` (≥ 2.36).
3. Refaire la fusion à l'écart sans toucher la branche :
   ```
   git worktree add --detach ../redo <merge>^1
   git -C ../redo merge --no-commit <merge>^2      # rejoue le conflit d'origine
   ```
4. Corriger sur la branche par un **nouveau commit** (ou amend si non publié), en s'appuyant sur `git-conflicts`.

## 6.11 Historique modifié par erreur (amend, squash, filter)
Retrouver l'ancienne pointe dans le reflog, branche de secours, comparer (`range-diff`), puis restaurer comme `SKILL.md` §6.4. Si l'historique réécrit a été poussé et récupéré par d'autres : coordination humaine obligatoire.

## 6.12 Fichier supprimé dans un commit ancien
```
git log --diff-filter=D --oneline -- <chemin>
git restore --source=<sha>^ -- <chemin>      # confirmation
```
