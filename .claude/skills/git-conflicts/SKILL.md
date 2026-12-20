---
name: git-conflicts
description: Résout des conflits Git en comprenant l'intention des deux côtés. Charger quand un conflit est présent ou doit être résolu - pendant un merge, rebase, cherry-pick, revert, stash pop/apply ou am - qu'il soit de contenu, add/add, modify/delete, rename/rename, rename/delete, binaire, de configuration, de lockfile, de migration, de refactorisation ou de signature ; aussi pour un conflit sémantique suspecté après une fusion sans conflit textuel, ou pour relire une résolution passée. Suffit seul pour terminer l'opération en cours (stages, ours/theirs selon l'opération, add, --continue, --abort, --skip). Ne pas charger pour prévoir des conflits avant une intégration (git-integration), pour expliquer ce qu'est un conflit en général (git-fundamentals ou réponse directe), ni pour défaire une fusion déjà terminée (git-recovery).
---

# git-conflicts — Comprendre puis résoudre les conflits

## 1. Objectif et principes non négociables

Produire une résolution qui **préserve l'intention des deux côtés**, la justifier, et la vérifier.

1. **Jamais** de choix systématique « ours » ou « theirs » (ni `-X ours`, ni `checkout --theirs` en masse). Un côté ne peut être retenu entièrement qu'après avoir établi, fichier par fichier, que l'autre côté est réellement obsolète ou régénérable — et en le disant.
2. Comprendre **base → ours** et **base → theirs** avant d'éditer. Un conflit textuel est le symptôme ; l'objet de l'analyse est l'intention.
3. Toute résolution qui **supprime** une modification présente dans l'une des branches doit être signalée : « Cette résolution supprime une modification présente dans l'autre branche : … ».
4. Si l'intention est indéterminable : « Je ne peux pas déterminer avec certitude l'intention de cette modification » → proposer les options et demander.
5. Éditer des fichiers, `git add`, `git rm`, `--continue`, `--abort`, `--skip` sont des modifications : mode Préparation/Exécution, avec confirmation.

## 2. Situations de chargement

Conflit signalé par merge / rebase / cherry-pick / revert / `stash pop|apply` / `am` ; revue d'une résolution passée (`git show --remerge-diff`, §7) ; suspicion de conflit sémantique sans conflit textuel. Ce Skill suffit pour mener l'opération en cours à son terme (§4 étape 5, §9) : `git-integration` n'est utile que si l'utilisateur veut changer de stratégie (refaire autrement, pousser). La simple *prévision* de conflits avant un merge relève de `git-integration` (`merge-tree`).

**Cas spécifiques** : `cas-specifiques.md`, dans le même dossier que ce fichier, détaille les binaires et Git LFS (§5.5), les fichiers de configuration (§5.6), les dépendances et lockfiles (§5.7), les migrations (§5.8), les refactorisations (§5.9), les signatures (§5.10), les sous-modules (§5.11), les conflits sémantiques (§6), les outils mergetool / rerere / stratégies / pilotes (§8) et un exemple complet (§10). Le lire avec l'outil Read **seulement** quand l'un de ces cas est présent.

## 3. Concepts

### 3.1 Les trois versions et l'index
Pendant un conflit, l'index contient jusqu'à trois *stages* par chemin :

| Stage | Contenu | Lecture |
|---|---|---|
| 1 | base commune | `git show :1:chemin` |
| 2 | « ours » (HEAD au moment de l'opération) | `git show :2:chemin` |
| 3 | « theirs » (ce qu'on intègre / rejoue) | `git show :3:chemin` |

`git ls-files -u` liste les entrées (mode, SHA, stage). Un stage absent signifie que le fichier n'existe pas de ce côté (ajout ou suppression). Le working tree contient la fusion automatique avec marqueurs (fichiers texte) ou une des versions (binaires).

Comparer le fichier en cours avec chaque version : `git diff --base -- f`, `git diff --ours -- f`, `git diff --theirs -- f` (équivalents `-1`, `-2`, `-3`). Comparer deux versions entre elles : `git diff :1:f :3:f` (ce que theirs a changé par rapport à la base).

### 3.2 Que signifient « ours » et « theirs » ? (merge et rebase observés avec Git 2.43 ; autres lignes d'après la documentation)

| Opération | ours (stage 2, HEAD) | theirs (stage 3) |
|---|---|---|
| `git merge X` | branche courante | X |
| `git rebase U` (sur la branche B) | **U et les commits de B déjà rejoués** | **le commit de B en cours de rejeu** |
| `git cherry-pick C` | branche courante | C |
| `git revert C` | branche courante | l'inverse de C (base = C, theirs = C^) |
| `git stash pop/apply` | branche courante | le stash |
| `git pull --rebase` | l'upstream | vos commits locaux |

L'inversion pendant un rebase est la source d'erreur la plus fréquente : « garder mes changements » pendant un rebase = **theirs**. Pour savoir quel commit est rejoué : `git show REBASE_HEAD` (rebase), `git show CHERRY_PICK_HEAD`, `git show REVERT_HEAD`, et `git status` (« Last commands done / Next commands to do »).

### 3.3 Marqueurs
Style par défaut (`merge`) : `<<<<<<< ours` / `=======` / `>>>>>>> theirs`. Le style `diff3` ajoute `||||||| base` ; `zdiff3` (Git ≥ 2.35) fait de même en sortant des marqueurs les lignes communes. **Toujours analyser avec la base** : sans elle on ne peut pas savoir qui a changé quoi.

Recréer les marqueurs d'un fichier avec la base, sans modifier la configuration :
```
git checkout --conflict=zdiff3 -- chemin      # (ou diff3) ; ÉCRASE les éditions déjà faites sur ce fichier
```
Pour toute une opération : `git -c merge.conflictStyle=zdiff3 merge X`. Attention, recréer les marqueurs écrase la résolution partielle du fichier : demander confirmation s'il a déjà été édité.

### 3.4 Codes de statut (`git status --porcelain`), observés avec Git 2.43

| Code | Situation | Stages présents |
|---|---|---|
| `UU` | modifié des deux côtés (contenu) | 1, 2, 3 |
| `AA` | ajouté des deux côtés (add/add) | 2, 3 |
| `UD` | modifié par nous, **supprimé par eux** | 1, 2 |
| `DU` | **supprimé par nous**, modifié par eux | 1, 3 |
| `AU` | ajouté par nous seulement (ex. destination de notre renommage dans rename/rename) | 2 |
| `UA` | ajouté par eux seulement (ex. destination de leur renommage) | 3 |
| `DD` | supprimé des deux côtés (ex. source d'un rename/rename) | 1 |

Les messages `CONFLICT (type): …` de la commande donnent le type exact (`content`, `add/add`, `modify/delete`, `rename/rename`, `rename/delete`, `file/directory`, `submodule`, `binary`). Les conserver pour l'analyse.

## 4. Méthodologie

### Étape 0 — État
`git status` (il indique l'opération en cours). Identifier l'opération en cours, la branche, le commit rejoué, les modifications non commitées **préexistantes** (un merge refuse normalement de démarrer si elles touchent les mêmes fichiers ; un `stash pop` en conflit mélange tout).

### Étape 1 — Inventaire
```
git status
git diff --name-only --diff-filter=U
git ls-files -u
```
Pour chaque fichier : type de conflit, nature (code, config, lockfile, migration, binaire, généré), taille. Pour un binaire, une configuration, un lockfile, une migration, un sous-module : lire la section correspondante de `cas-specifiques.md`.

### Étape 2 — Intention de chaque côté
```
# merge :
B=$(git merge-base HEAD MERGE_HEAD)                 # PowerShell : $B = git merge-base HEAD MERGE_HEAD
git log --oneline --left-right HEAD...MERGE_HEAD -- chemin
git diff $B HEAD -- chemin           # ce que ours a fait
git diff $B MERGE_HEAD -- chemin     # ce que theirs a fait
git log --merge -p -- chemin         # commits des deux côtés touchant le fichier (pendant un merge)
# rebase / cherry-pick : le changement rejoué est
git show REBASE_HEAD -- chemin       # ou CHERRY_PICK_HEAD
```
Lire les messages de commit, tickets cités, tests ajoutés. Formuler pour chaque côté une phrase : « ours renomme `fetchUser` en `loadUser` et ajoute un cache » ; « theirs ajoute un paramètre `timeout` à `fetchUser` ». Si la phrase ne peut pas être écrite, l'intention n'est pas comprise.

### Étape 3 — Classer chaque hunk
| Cas | Résolution |
|---|---|
| Changements identiques | garder une fois |
| Changements indépendants dans la même zone (ex. deux imports, deux entrées de liste) | combiner, en respectant l'ordre/le tri attendu |
| Un côté déplace/renomme/refactorise, l'autre modifie le comportement | appliquer la modification de comportement **dans la nouvelle structure** (`cas-specifiques.md` §5.9) |
| Un côté supprime, l'autre modifie | déterminer pourquoi la suppression (code mort ? déplacé ? remplacé ?) avant de choisir |
| Intentions incompatibles (deux valeurs différentes d'un même paramètre, deux algorithmes) | ne pas trancher seul : exposer les options, leurs effets, recommander, demander |

### Étape 4 — Rédiger la résolution
Éditer le fichier pour obtenir le résultat voulu (pas seulement retirer les marqueurs). Ne jamais laisser de code des deux versions « au cas où ». Conserver le style du fichier (indentation, fins de ligne).

### Étape 5 — Vérifier (voir §7), puis marquer résolu
`git add <fichier>` (ou `git rm <fichier>` si la résolution est la suppression), puis, après confirmation : `git merge --continue` / `git rebase --continue` / `git cherry-pick --continue` / `git revert --continue`. Sans éditeur interactif : `git -c core.editor=true rebase --continue` (garde le message proposé) ou `git commit --no-edit` pour un merge.

## 5. Procédures par type de conflit

### 5.1 Contenu (`UU`)
Méthode générale §4. Cas fréquents : listes (imports, routes, enums, entrées de changelog) → union ordonnée ; constantes modifiées des deux côtés → décision fonctionnelle à justifier ; blocs déplacés par un côté → relire `git diff $B theirs` et réappliquer.

### 5.2 Add/add (`AA`)
Deux fichiers créés indépendamment au même chemin. Ce n'est pas forcément le même fichier : comparer `:2:` et `:3:`. Fusionner si même rôle ; sinon l'un doit être renommé et ses références mises à jour (et le signaler).

### 5.3 Modify/delete (`UD` / `DU`)
```
git log --oneline --diff-filter=D -1 <côté-qui-supprime> -- chemin    # commit de suppression
git show <ce-commit> --stat                                         # déplacé ? remplacé ?
git diff $B <côté-qui-modifie> -- chemin                            # modification à préserver
```
- Suppression volontaire et modification devenue sans objet → `git rm chemin` et le dire.
- Fichier déplacé/remplacé ailleurs → reporter la modification dans le nouvel emplacement, puis `git rm` l'ancien.
- Suppression accidentelle ou modification toujours nécessaire → garder (`git add chemin`) et signaler que la suppression de l'autre branche est annulée.

### 5.4 Rename/rename, rename/delete, renommages de répertoires
Exemple observé (`a.txt` renommé `c.txt` par ours et `b.txt` par theirs) : `DD a.txt`, `AU c.txt`, `UA b.txt`. Choisir **un** nom et résoudre les **trois** entrées (confirmation requise) :
```
git rm --cached b.txt ; Remove-Item b.txt    # nom abandonné (Bash : rm b.txt)
git add c.txt                                # nom retenu
git rm --cached a.txt                        # source DD, absente du disque
```
puis rechercher les références à l'ancien nom et au nom abandonné (`git grep -n "b.txt"`, imports, chemins de build). Rename/delete : décider si le fichier renommé doit survivre (même analyse que modify/delete). La détection de renommage est heuristique (similarité 50 % par défaut) : un fichier très modifié et renommé apparaît comme delete + add ; `git merge -X find-renames=30% …` peut aider (à justifier).

### 5.5 à 5.11 → `cas-specifiques.md`
Binaires et LFS (5.5) · configuration JSON/YAML/TOML (5.6) · manifestes et lockfiles : résoudre le manifeste, **régénérer** le lockfile avec l'outil du projet, jamais le fusionner à la main (5.7) · migrations de base de données (5.8) · refactorisations simultanées (5.9) · signatures et interfaces (5.10) · sous-modules (5.11).

## 6. Conflits sémantiques → `cas-specifiques.md` §6

Fusion sans conflit textuel mais incohérente (fonction renommée d'un côté et appelée de l'autre, signature, constante, migration parallèle, clé dupliquée) : détection par intersection des fichiers et des symboles modifiés, puis compilation et tests. Présenter les constats comme **risques** ou **hypothèses** tant qu'aucun test ne les confirme.

## 7. Vérification après résolution (obligatoire)

1. Plus aucune entrée non fusionnée : `git ls-files -u` vide, `git diff --name-only --diff-filter=U` vide.
2. Plus aucun marqueur : `git diff --check` et `git diff --cached --check` (signalent `leftover conflict marker`, y compris après `git add` ; observé) **et** recherche explicite :
   `git grep -n -E '^(<<<<<<<|>>>>>>>|\|\|\|\|\|\|\|)( |$)|^=======$'` — interpréter : `=======` est légitime en reStructuredText/Markdown.
3. Relire le résultat face à chaque parent : `git diff --cached HEAD -- f` (ce que la fusion apporte à ours) et `git diff --cached MERGE_HEAD -- f` (ce qu'elle apporte à theirs). Toute ligne d'un côté absente du résultat doit être **voulue**.
4. Syntaxe des fichiers de configuration ; compilation ; tests pertinents (à proposer ; à exécuter seulement s'ils sont autorisés et ne modifient rien d'inattendu).
5. Après commit du merge : `git show --remerge-diff HEAD` (Git ≥ 2.36) montre exactement en quoi la résolution diffère de la fusion automatique — idéal pour la relecture.
6. Les modifications non commitées préexistantes de l'utilisateur sont intactes.

## 8. Outils → `cas-specifiques.md` §8

`git mergetool` (à proposer à l'utilisateur, inutilisable sans terminal), `checkout -m`, rerere, stratégies `-X ours|theirs` (hunks en conflit seulement) et `-s ours` (ignore l'autre branche), pilotes de merge. Toute stratégie « un côté » exige une justification par fichier.

## 9. Abandonner proprement

`git merge --abort`, `git rebase --abort`, `git cherry-pick --abort`, `git revert --abort` restaurent l'état d'avant l'opération et **perdent les résolutions faites**. La documentation de `git merge --abort` précise qu'il peut ne pas reconstruire des modifications non commitées présentes avant le merge : d'où la règle de démarrer avec un working tree propre (ou un snapshot, cf. `git-recovery`). `git rebase --skip` abandonne le commit courant — ses changements **disparaissent** de la branche réécrite : à signaler et à confirmer.

## 10. Exemple complet → `cas-specifiques.md` §10

## 11. Erreurs fréquentes

Résoudre sans la base ; inverser ours/theirs pendant un rebase ; `git add .` qui marque résolus des fichiers encore pleins de marqueurs ; supprimer silencieusement un côté ; fusionner un lockfile à la main ; oublier les fichiers sans conflit textuel touchés par les deux côtés ; `--skip` sans comprendre ; relancer `checkout --conflict` sur un fichier déjà résolu ; laisser des `*.orig`.

## 12. Compte rendu de résolution (par fichier)

```
Fichier : src/x.py — CONFLICT (content), UU
Ours    : <intention, commits>          Theirs : <intention, commits>
Décision : <combinaison / choix> — Justification : <pourquoi>
Supprimé d'un côté : <rien | quoi, et pourquoi>
Vérifié (observé) : marqueurs absents, git diff --check OK, <tests exécutés ou NON exécutés>
Risques / hypothèses : <…>
```

## 13. Critères de fin

`git ls-files -u` vide ; aucun marqueur ; chaque fichier résolu justifié ; aucune suppression involontaire d'un côté ; syntaxe/compilation/tests vérifiés ou explicitement listés comme non vérifiés ; opération terminée (`--continue`) **ou** laissée en cours à la demande de l'utilisateur avec l'état exact décrit ; modifications préexistantes intactes.
