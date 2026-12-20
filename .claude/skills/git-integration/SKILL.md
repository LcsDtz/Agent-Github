---
name: git-integration
description: Prépare et exécute les opérations qui intègrent, transfèrent ou annulent volontairement des commits - merge (fast-forward, no-ff, squash, stratégies), rebase (classique, --onto, interactif sans éditeur, squash/fixup/reword/reorder), cherry-pick, revert (y compris d'un merge ou d'un commit déjà poussé), backport, mise à jour de la branche d'une PR, push et force-with-lease. Couvre plan, prérequis, prévision des conflits (merge-tree), risques, annulation, vérification, branche personnelle ou partagée. Ne pas charger pour résoudre un conflit déjà présent (git-conflicts), pour seulement comprendre ou comparer des commits (git-analysis), pour récupérer un travail perdu ou défaire une opération ratée (git-recovery), ni pour expliquer merge/rebase sans opération à préparer (git-fundamentals).
---

# git-integration — Intégrer, transférer, annuler

## 1. Objectif

Pour chaque opération : **prérequis → vérifications → commande exacte → risques → annulation → vérification après**. L'agent prépare un plan, obtient une confirmation explicite pour **cette** opération, l'exécute, vérifie, rend compte.

Ce Skill se suffit pour préparer, exécuter et vérifier ces opérations (y compris la liste des commits concernés et la prévision des conflits). Charger en plus, **au moment où c'est nécessaire** : `git-conflicts` si un conflit apparaît et doit être résolu ; `git-analysis` si l'utilisateur demande une analyse approfondie des changements ; `git-recovery` si une opération a déjà mal tourné.

**Opérations avancées** : `operations-avancees.md`, dans le même dossier que ce fichier, détaille les stratégies, pilotes et messages de merge (§4), le rebase interactif sans terminal — fixup/autosquash, liste todo préparée (§5.2) —, le backport (§9), la réécriture locale ciblée — amend, reword, réordonner, découper (§10) — et la préparation de la branche d'une PR (§11). Le lire avec l'outil Read **seulement** pour l'une de ces opérations.

## 2. Branche personnelle ou partagée ?

Réécrire (rebase, amend, reset, squash, force push) n'est acceptable que sur une branche **non publiée** ou **personnelle**. Indices (aucun n'est une preuve ; en cas de doute, considérer la branche comme partagée et demander) :

```
git branch -r --contains <pointe>             # déjà poussée ?
git log --format='%an <%ae>' <remote>/<b> | sort -u    # PowerShell : | Sort-Object -Unique
git for-each-ref --format='%(refname:short) %(upstream:short)' refs/heads
```
- Branche nommée `main`, `master`, `develop`, `release/*`, `hotfix/*`, `prod*` → partagée.
- Plusieurs auteurs, PR ouverte, autre branche basée dessus → partagée.
- « Cette opération risque de réécrire un historique partagé » doit être dit avant toute réécriture d'une branche poussée.

## 3. Prérequis communs (avant toute opération)

1. `git status --short --branch` (inspection obligatoire avant une modification, agent §3) : branche, modifications indexées / non indexées / non suivies, opération en cours ; `git stash list` et `git worktree list` si utile.
2. **Working tree propre** pour merge/rebase/cherry-pick/revert. Sinon, proposer (sans l'imposer) : commit WIP sur une branche, `git stash push -u -m "<raison>"` (en expliquant ce qui est stocké et comment le récupérer : `git stash list`, `git stash apply stash@{n}`), ou `git worktree add` pour travailler ailleurs. Ne jamais stasher automatiquement.
3. `git fetch <remote>` si l'opération concerne un état distant (met à jour `refs/remotes/*` : mode Préparation, à annoncer).
4. Point de retour : noter le SHA (`git rev-parse HEAD`) ; pour une réécriture, créer une référence de sauvegarde (non destructif) : `git branch sauvegarde/<branche>-<AAAAMMJJ-HHMM> HEAD`.
5. Prévoir les conflits sans rien modifier (Git ≥ 2.38) :
   ```
   git merge-tree --write-tree --name-only --messages <cible> <source>
   ```
   Code retour 0 = fusion propre, 1 = conflits (liste des fichiers et messages `CONFLICT (...)` ; observé avec Git 2.43), autre = erreur. Ne touche ni l'index, ni le working tree, ni les références (documenté) mais **crée des objets** non référencés : opération de Préparation, à annoncer.
6. Plan écrit + confirmation explicite.

## 4. Merge

| Forme | Commande | Effet sur l'historique |
|---|---|---|
| Fast-forward seulement | `git merge --ff-only X` | aucun commit créé ; échoue si divergence (sûr) |
| Défaut | `git merge X` | ff si possible, sinon commit de merge |
| Toujours un commit de merge | `git merge --no-ff X` | conserve la trace de la branche (`--first-parent` lisible) |
| Squash | `git merge --squash X` puis `git commit` | un seul commit ordinaire, **sans lien** avec X : X apparaît non fusionnée (`git branch -d X` refusera), et la refusionner rejoue ses changements |

Options utiles : `--no-edit` (message par défaut, pas d'éditeur), `-m "message"`, `--no-commit` (s'arrêter avant le commit pour inspecter), `--log` (liste des commits dans le message), `--signoff` si le projet l'exige. Stratégies (`-s`, `-X`), pilotes de merge et convention de message : `operations-avancees.md` §4.

**Vérification après** : `git log --oneline --graph -10`, `git show --stat HEAD`, `git diff ORIG_HEAD HEAD --stat` (ce que la fusion a apporté), `git status` propre, tests.

**Annuler** :
- non poussé : `git reset --keep ORIG_HEAD` (refuse si une modification locale serait écrasée ; préférer à `--hard`) — confirmation ;
- poussé : `git revert -m 1 <merge>` (voir §8.2) ;
- en cours : `git merge --abort`.

## 5. Rebase

### 5.1 Formes
```
git rebase <upstream>                       # rejoue upstream..HEAD sur upstream
git rebase --onto <nouvelle-base> <ancienne-base> [<branche>]
git rebase --keep-base <upstream>           # réorganiser sans changer de base
```
`--onto` — exemple : `topic` a été créée depuis `feature` ; `feature` est fusionnée dans `main` ; ne garder que les commits propres à `topic` :
```
git rebase --onto main feature topic        # rejoue feature..topic sur main
```
Vérifier d'abord la liste exacte qui sera rejouée : `git log --oneline feature..topic`.

Options : `--rebase-merges` (préserve la topologie des merges ; sans elle les merges sont aplatis et leurs résolutions perdues), `--update-refs` (≥ 2.38, déplace aussi les branches empilées), `--autostash` (stash automatique : déconseillé à l'agent ; un conflit au dépilement laisse le stash en place), `--exec "<cmd>"` / `-x` (exécute une commande après chaque commit, ex. tests), `--autosquash`, `--signoff`, `--committer-date-is-author-date`.

### 5.2 Rebase interactif sans terminal
L'agent ne peut pas utiliser d'éditeur : `git rebase -i` exige un séquenceur non interactif (fixup/autosquash ou liste todo préparée : `operations-avancees.md` §5.2).

Cas le plus courant, « regrouper les N derniers commits en un seul » sur une branche personnelle : `git reset --soft HEAD~N` (ou `<base>`) puis `git commit -m "…"` — confirmation ; la branche de sauvegarde (§3.4) garde l'original ; vérifier avec `git diff sauvegarde/<b> <b>` (doit être vide).

### 5.3 Conflits pendant un rebase
Ours = la nouvelle base + commits déjà rejoués ; theirs = le commit en cours (`git show REBASE_HEAD`). Résoudre selon `git-conflicts`, `git add`, puis `git -c core.editor=true rebase --continue`. `--skip` supprime le commit courant de la branche (à confirmer). `--abort` revient à l'état initial. Un rebase peut s'arrêter plusieurs fois : refaire l'inventaire à chaque arrêt.

### 5.4 Vérifier un rebase
```
git range-diff sauvegarde/<b>...<b>      # compare commit par commit ancienne et nouvelle série
git log --oneline <upstream>..<b>
git diff sauvegarde/<b> <b> --stat       # différences de contenu = changements de l'upstream (+ résolutions)
```
Dans `range-diff`, `=` = identique, `!` = modifié (résolution de conflit), `<`/`>` = commit disparu/apparu : tout `<` inattendu est un commit perdu.

### 5.5 Publier un rebase
Une branche réécrite et déjà poussée ne peut être publiée qu'en force. Uniquement sur une branche **personnelle**, après confirmation :
```
git push --force-with-lease=<b>:<sha-distant-attendu> --force-if-includes <remote> <b>
```
`<sha-distant-attendu>` = valeur de `<remote>/<b>` observée **avant** le rebase. Jamais de force push sur une branche partagée (le hook le bloque pour les noms protégés).

**Annuler un rebase terminé** : `git reset --keep sauvegarde/<b>` ou `git reset --keep '<b>@{1}'` après vérification dans `git reflog show <b>` (cf. `git-recovery`).

## 6. Merge ou rebase ?

| Critère | Merge | Rebase |
|---|---|---|
| Historique | réel, non linéaire | linéaire, réécrit |
| SHA existants | conservés | **changés** (nouveaux commits) |
| Branche partagée | sûr | interdit sans accord de tous |
| Conflits | résolus une fois | potentiellement à chaque commit rejoué |
| Traçabilité | commit de merge, `--first-parent` | perdue (sauf message) |
| Bisect | commits intermédiaires intacts | commits rejoués parfois non testés |
| Annulation | `revert -m 1` | reflog / sauvegarde |

Recommander selon la convention du dépôt (`git log --merges --oneline | wc -l` vs historique linéaire, règles de la PR). Ne pas imposer une préférence.

## 7. Cherry-pick

```
git cherry-pick -x <sha>                 # -x ajoute "(cherry picked from commit …)" : recommandé pour un backport
git cherry-pick -x A^..B                 # A à B inclus ; "A..B" EXCLUT A (sémantique des plages)
git cherry-pick -m 1 <merge>             # rejoue un merge par rapport à son 1er parent
git cherry-pick --no-commit <sha>        # applique sans commiter (pour inspecter/combiner)
```
**Avant** :
- Doublons : `git cherry -v <cible> <source>` (`-` = déjà présent sous forme équivalente) ; `git log --oneline --cherry-pick --right-only <cible>...<source>`.
- **Dépendances** : pour chaque commit, les commits antérieurs non sélectionnés qui touchent les mêmes fichiers : `git log --oneline <cible>..<sha>~1 -- <fichiers du commit>`. Cette recherche par fichier **rate les dépendances entre fichiers** (fonction définie dans `util` et appelée dans `app`) : la compléter par les symboles utilisés par le commit, `git log --oneline -S'<symbole>' <cible>..<sha>~1`. Un commit qui utilise une fonction introduite par un commit non sélectionné compilera mal ou se comportera différemment, souvent **sans conflit**.
- Prévision sans toucher index ni working tree (Git ≥ 2.40, crée des objets) : `git merge-tree --write-tree --merge-base=<sha>^ <cible> <sha>` simule le cherry-pick.
- Ordre : du plus ancien au plus récent (`git log --reverse`).

**Risques** : intégration partielle d'une fonctionnalité, commit dupliqué si la branche source est fusionnée plus tard (contenu identique sous deux SHA, conflits possibles), perte du contexte.
**Annuler** : en cours `git cherry-pick --abort` ; terminé et non poussé `git reset --keep HEAD~<n>` ; poussé `git revert`.

## 8. Revert

### 8.1 Commits ordinaires
```
git revert <sha>                 # crée un commit inverse
git revert --no-commit A^..B     # prépare l'annulation d'une série, un seul commit ensuite
```
Les commits d'une plage sont annulés du plus récent au plus ancien (ordre de parcours de l'historique ; contrôler avec `git log` après coup). Revert ne réécrit rien : sûr sur une branche partagée. Il peut entrer en conflit si du code postérieur dépend du commit annulé : analyser avec `git-conflicts` (ours = état actuel, theirs = état sans le commit).

### 8.2 Revert d'un merge
```
git revert -m 1 <merge>          # annule ce que le merge a apporté au parent 1
```
Conséquence majeure (documentée par Git, « How to revert a faulty merge ») : l'historique considère toujours la branche comme fusionnée. Si la branche est corrigée puis refusionnée, **seuls les nouveaux commits** arrivent ; les changements d'origine restent annulés. Pour les réintégrer : d'abord **revert du revert** (`git revert <sha-du-revert>`), puis merger les corrections. L'expliquer systématiquement lors d'un revert de merge.

## 9. Backport → `operations-avancees.md` §9

Identifier les commits (ticket, symbole, PR), vérifier ceux déjà présents (`git cherry -v`), dépendances (§7), branche `backport/<ticket>-<maint>` puis `cherry-pick -x`, adaptation et tests sur la branche de maintenance.

## 10. Réécriture locale ciblée → `operations-avancees.md` §10

Amend, fixup d'un commit ancien, reword, réordonner, supprimer, découper un commit — branche personnelle uniquement.

## 11. Préparer la branche d'une Pull Request → `operations-avancees.md` §11

## 12. Push

Toujours explicite : `git push <remote> <branche>` ; jamais `--all`, `--mirror`, `--tags` sans demande précise ; vérifier avant `git log --oneline <remote>/<b>..<b>` (ce qui sera publié) et `git push --dry-run`. Première publication : `git push -u <remote> <b>`. Force push : §5.5 uniquement.

## 13. Erreurs fréquentes

Confondre `A..B` et `A^..B` dans un cherry-pick ; rebaser une branche sur laquelle d'autres ont basé du travail ; `--force` au lieu de `--force-with-lease` ; `pull` avec une configuration inconnue ; squash merge puis réutilisation de la branche ; revert d'un merge sans expliquer la réintégration ; oublier `--rebase-merges` sur une branche contenant des merges ; `merge --abort` avec des modifications non commitées préexistantes.

## 14. Critères de fin

L'opération demandée est terminée (aucune opération en cours), le graphe correspond au plan (`git log --graph`), les commits attendus sont présents et aucun n'a disparu (`range-diff`/`cherry`), le working tree est dans l'état attendu, les modifications préexistantes sont intactes, la référence de sauvegarde est signalée (et peut être supprimée plus tard par l'utilisateur), les vérifications/tests effectués sont listés comme effectués et les autres comme à faire.
