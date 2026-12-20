---
name: git-recovery
description: Récupère des données et répare un dépôt après une erreur sans aggraver la perte - reset --hard, checkout ou restore involontaire, commit, branche ou stash supprimé ou perdu, rebase, merge ou cherry-pick ratés à défaire, conflit mal résolu, commit fait sur la mauvaise branche, staging incorrect, HEAD détaché abandonné, historique réécrit par erreur. Utilise reflog, fsck, objets orphelins, branches de secours, reset --keep et restore, et dit ce qui est irrécupérable. Ne pas charger pour annuler volontairement un commit sain, même déjà poussé (git-integration, revert), pour un conflit en cours (git-conflicts), ni pour expliquer reset/restore/revert sans incident (git-fundamentals).
---

# git-recovery — Récupérer sans aggraver

## 1. Objectif et priorités

1. **Ne rien perdre de plus.** Arrêter les manipulations. Ne pas lancer `gc`, `prune`, `reflog expire`, `clean`, `reset --hard`, ni « re-cloner et supprimer l'ancien dossier ».
2. **Diagnostiquer l'état réel** avant toute proposition (commandes en lecture seule ci-dessous).
3. **Poser une référence de sauvegarde** avant toute réparation qui déplace une branche ou touche le working tree.
4. Choisir la réparation **la moins destructrice** : créer une branche > `reset --keep` > `revert` > `reset --hard` (dernier recours, avec confirmation et sauvegarde).
5. Vérifier puis rendre compte de ce qui est récupéré **et de ce qui ne l'est pas**.

Phrase type : « Je recommande de ne pas exécuter cette commande avant d'avoir sauvegardé cet état. »

**Procédures rares** : `procedures-rares.md`, dans le même dossier que ce fichier, détaille le listage en masse des objets orphelins (§3), le cherry-pick incorrect (§6.7), le conflit mal résolu (§6.8), l'historique réécrit par erreur (§6.11) et le fichier supprimé dans un commit ancien (§6.12). Le lire avec l'outil Read **seulement** pour l'un de ces cas.

## 2. Ce qui est récupérable

| Donnée perdue | Récupérable ? | Où |
|---|---|---|
| Commit (même supprimé d'une branche, amendé, rebasé) | Oui, tant qu'il n'est pas élagué | reflog de la branche / de HEAD, `git fsck` |
| Branche supprimée | Oui (le reflog **de la branche** est supprimé avec elle) | message `Deleted branch x (was <sha>)`, reflog de HEAD, fsck, copie distante `<remote>/x` |
| Stash supprimé (`drop`, `clear`) | Oui, tant qu'il n'est pas élagué | `git fsck --unreachable` (commit de type « WIP on … ») |
| Contenu indexé (`git add`) puis perdu | Partiellement : contenu oui, **nom de fichier non** | blobs orphelins (`git fsck --lost-found` → `.git/lost-found/other/`) |
| Modification jamais indexée ni commitée | **Non**, par Git | historique local de l'IDE, sauvegarde système, corbeille |
| Fichier non suivi supprimé par `git clean` | **Non**, par Git | idem |

Durées par défaut (configurables) avant élagage par `git gc` : entrées de reflog 90 jours (`gc.reflogExpire`), 30 jours pour celles devenues inaccessibles (`gc.reflogExpireUnreachable`) ; objets inaccessibles non référencés : 2 semaines (`gc.pruneExpire`). `git gc --auto` peut se déclencher après certaines commandes : agir sans tarder.

## 3. Diagnostic (lecture seule)

```
git status
git stash list
git reflog --date=iso -n 40                 # mouvements de HEAD (ce worktree)
git reflog show --date=iso <branche> -n 20  # mouvements d'une branche
git log --oneline --graph --decorate --all -30
git fsck --no-reflogs --unreachable         # objets non atteignables depuis les refs (hors reflog)
git fsck --lost-found                       # ÉCRIT les objets orphelins dans .git/lost-found (Préparation, à annoncer ; n'altère rien d'autre)
```
PowerShell : citer les révisions avec accolades (`'HEAD@{1}'`). Lire les messages du reflog : `reset: moving to …`, `rebase (start)`, `rebase (finish)`, `commit (amend)`, `checkout: moving from A to B`, `merge X: Fast-forward`, `cherry-pick: …`, `pull: …`.

Inspecter un candidat avant de le restaurer :
```
git show --stat <sha>
git log --oneline -5 <sha>
git diff <sha> HEAD --stat
```

Objets orphelins en masse (lister tous les commits inaccessibles avec date et message, Bash et PowerShell) : `procedures-rares.md` §3.

## 4. Sauvegarder avant de réparer (non destructif)

| Quoi | Commande | Remarque |
|---|---|---|
| Position d'une branche / d'un commit | `git branch rescue/<nom>-<AAAAMMJJ> <sha>` | instantané, n'altère rien |
| Modifications suivies non commitées (index + working tree) | `git stash create` → crée un commit et affiche son SHA sans toucher working tree ni index ; puis `git update-ref refs/rescue/wip-<date> <sha>` (deux commandes de Préparation, à annoncer) | ne contient **pas** les fichiers non suivis |
| Fichiers non suivis | copie de fichiers hors du dépôt, ou `git stash push -u` (modifie le working tree : à expliquer et confirmer) | |
| Tout le dépôt avant une réparation lourde | copie du dossier complet, `.git` inclus (`Copy-Item -Recurse` / `cp -a`) | seule sauvegarde qui conserve reflogs, stashes, config, hooks |

`git clone --mirror` ne conserve ni reflog, ni stash, ni working tree : insuffisant comme sauvegarde de récupération.

## 5. Choisir l'outil de réparation

| Outil | Quand | Risque |
|---|---|---|
| `git branch <nom> <sha>` | ramener un commit/une branche perdu(e) | aucun |
| `git cherry-pick <sha>` | rapporter un commit précis sur la branche courante | conflits possibles |
| `git reset --keep <sha>` | redéplacer la branche courante (non publiée) ; **refuse** si une modification locale serait écrasée (documenté) | réécrit la branche |
| `git reset --soft <sha>` | défaire des commits en gardant tout indexé | réécrit la branche |
| `git reset --merge` | sortir d'un état de merge raté en gardant les modifications non liées | |
| `git revert <sha>` | annuler un commit **publié** | aucun sur l'historique |
| `git restore --source=<sha> -- <chemin>` | récupérer un fichier d'une version donnée | écrase ce chemin dans le working tree |
| `git restore --staged <chemin>` | désindexer | aucun sur le working tree |
| `git reset --hard <sha>` | dernier recours, working tree jetable confirmé | **perte définitive** des modifications non commitées |

## 6. Procédures

### 6.1 Reset involontaire (`reset --hard HEAD~n`, mauvais `reset`)
1. `git reflog` → repérer l'entrée **avant** `reset: moving to …` (souvent `HEAD@{1}`) ; `git show --stat 'HEAD@{1}'`.
2. `git branch rescue/avant-reset 'HEAD@{1}'`.
3. Si le working tree est propre ou ne contient que des modifications à garder : `git reset --keep rescue/avant-reset` (confirmation). Sinon, laisser la branche de secours et expliquer les options.
4. Modifications **non commitées** écrasées par `--hard` : seules celles qui avaient été indexées peuvent exister comme blobs orphelins (§3, `git fsck --lost-found`, puis `git show <blob>` pour identifier le contenu). Le dire clairement.

### 6.2 Commit perdu (amend, rebase, `reset`, HEAD détaché abandonné)
`git reflog` / `git reflog show <branche>` → SHA → `git branch rescue/<nom> <sha>` → réintégrer par cherry-pick, merge ou `reset --keep` selon le cas. HEAD détaché : chercher `checkout: moving from <sha> to <branche>` ; le `<sha>` de gauche est le dernier commit fait en détaché.

### 6.3 Branche supprimée
1. Message de suppression éventuellement visible dans l'historique de la conversation/terminal : `Deleted branch x (was abc1234)`.
2. `git reflog --format='%h %gs' | Select-String 'moving from x to'` (Bash : `grep 'moving from x to'`) : l'entrée **immédiatement plus ancienne** (ligne suivante dans `git reflog`) que « checkout: moving from x to … » est la dernière position connue de `x` quand elle était extraite. Contrôler avec `git log --oneline -5 <sha>`.
3. Sinon `git fsck --no-reflogs --unreachable` (§3) ; ou la copie distante `git branch x <remote>/x` si elle existe encore (`git branch -r`).
4. `git branch x <sha>` puis vérifier `git log --oneline -10 x`.

### 6.4 Mauvais rebase
- En cours : `git rebase --abort` (confirmation) revient exactement à l'état initial.
- Terminé : `git reflog show <b>` ; l'entrée juste avant `rebase (finish)`/`rebase (start)` est l'ancienne pointe (`<b>@{1}` en général, `ORIG_HEAD` tant qu'aucune autre opération ne l'a remplacé). Vérifier avec `git range-diff '<b>@{1}'...<b>`. Puis `git branch rescue/pre-rebase '<b>@{1}'` et, après confirmation, `git reset --keep rescue/pre-rebase`.
- Déjà poussé en force : la version précédente existe peut-être encore chez d'autres clones ou dans le reflog local ; republier l'ancienne version demande un nouveau force push → accord de l'équipe, exécution humaine sur une branche partagée.

### 6.5 Mauvais merge
- En cours : `git merge --abort` (ou `git reset --merge`).
- Terminé, non poussé : vérifier que `ORIG_HEAD` = pointe avant le merge (`git reflog` : entrée `merge X`) ; `git reset --keep ORIG_HEAD`. Pour un merge fast-forward, il n'y a pas de commit de merge : `HEAD~1` serait faux ; utiliser le reflog.
- Poussé : `git revert -m 1 <merge>` et expliquer la conséquence sur une réintégration future (`git-integration` §8.2).

### 6.6 Commit sur la mauvaise branche
Non poussé (cas : n commits faits sur `main` au lieu de `feature`) :
```
git branch feature-tmp                    # ou: git switch feature ; git cherry-pick <shas>
git reset --keep HEAD~n                   # sur main, après confirmation (vérifier n avec git log)
git switch feature-tmp
```
Poussé sur une branche partagée : ne pas réécrire ; `git revert` sur la mauvaise branche, `git cherry-pick` sur la bonne.

### 6.7 Cherry-pick incorrect → `procedures-rares.md` §6.7
En cours : `git cherry-pick --abort` ; terminé non poussé : `git reset --keep HEAD~n` ; poussé : `git revert`.

### 6.8 Conflit mal résolu → `procedures-rares.md` §6.8
Voir la résolution (`git show --remerge-diff <merge>`), refaire la fusion à l'écart dans un worktree temporaire, corriger par un nouveau commit.

### 6.9 Staging incorrect
| Problème | Réparation |
|---|---|
| Fichier indexé par erreur | `git restore --staged <f>` (ou `git reset -- <f>`) |
| Tout l'index à refaire | `git restore --staged :/` (le working tree reste intact ; préciser la portée avant) |
| `git rm --cached` par erreur | `git add <f>` |
| `git rm` par erreur (fichier supprimé du disque) | `git restore --staged --worktree --source=HEAD -- <f>` |
| Secret indexé | `git restore --staged <f>`, ajouter au `.gitignore` ; s'il a été commité localement : amend/rebase avant tout push ; poussé : rotation du secret d'abord |
| Fichier commité par erreur (dernier commit, non poussé) | `git rm --cached <f>` + `.gitignore` + `git commit --amend --no-edit` |

### 6.10 Stash perdu (`stash drop`/`clear`, `pop` interrompu)
```
git fsck --no-reflogs --unreachable        # repérer les "unreachable commit" ; messages "WIP on <b>" / "On <b>: <msg>"
git log --no-walk --format='%h %s' <sha>
git stash apply <sha>                      # confirmation ; ou: git branch rescue/stash <sha>
```
Un `stash pop` en conflit **ne supprime pas** le stash (documenté) : `git stash list` le montre encore.

### 6.11 Historique modifié par erreur → `procedures-rares.md` §6.11
Ancienne pointe dans le reflog, branche de secours, `range-diff`, puis restauration comme §6.4 ; si l'historique réécrit a été poussé : coordination humaine obligatoire.

### 6.12 Fichier supprimé dans un commit ancien → `procedures-rares.md` §6.12

## 7. Ce qu'il ne faut jamais faire pendant une récupération

`git gc`, `git prune`, `git reflog expire`, `git stash clear`, `git clean`, `git reset --hard` répétés « pour voir », supprimer le dossier et re-cloner, force push pour « remettre comme avant » sur une branche partagée, éditer les fichiers de `.git/`. Le hook `git-agent-guard` bloque une partie de ces commandes, mais l'interdiction s'applique quoi qu'il détecte.

## 8. Vérification

- La référence restaurée pointe sur le SHA attendu (`git rev-parse <b>`), son historique est le bon (`git log --oneline -10`).
- `git diff <sauvegarde> <b> --stat` correspond à ce qui était attendu.
- `git status` : aucune opération en cours, working tree dans l'état annoncé.
- Les modifications non commitées présentes au départ sont toujours là (comparer avec le snapshot `refs/rescue/wip-*` : `git diff <snapshot>`).
- Les références `rescue/*` créées sont listées dans le compte rendu ; l'utilisateur décidera de leur suppression (`git branch -d`, confirmation).

## 9. Critères de fin

Données récupérées identifiées par SHA et vérifiées ; données irrécupérables explicitement listées avec la raison ; aucune opération destructive exécutée sans sauvegarde ni confirmation ; références de secours indiquées ; recommandations pour éviter la récidive (working tree propre, `--force-with-lease`, `reset --keep`, branches de sauvegarde).
