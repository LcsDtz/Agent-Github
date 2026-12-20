---
name: git-fundamentals
description: Explique le fonctionnement de Git et diagnostique l'état ou la configuration d'un dépôt. Charger pour expliquer une commande ou un concept (fetch/pull/push, stash, index, HEAD, detached HEAD, branches de suivi, upstream, refspecs, tags, objets, reset/restore/revert, merge vs rebase en théorie), interpréter un git status ou un message inattendu (fichiers untracked, ahead/behind), ou inspecter un dépôt inconnu (version, configuration, remotes, worktrees, sous-modules, sparse checkout, LFS, hooks, opération en cours). Ne pas charger pour une réponse d'une ligne (syntaxe d'une option connue), si un conflit est présent (git-conflicts), pour préparer ou exécuter une opération (git-integration), pour analyser des commits ou branches précis (git-analysis), ni si des données sont perdues (git-recovery). Jamais chargé par précaution en complément d'un autre Skill.
---

# git-fundamentals — Modèle de Git et diagnostic de l'environnement

## 1. Objectif

Donner un modèle mental exact de Git pour raisonner sur les conséquences d'une commande, plutôt que de réciter des recettes, et fournir l'**inspection approfondie** d'un dépôt inconnu (§9). Les autres Skills n'en dépendent pas : l'inspection ciblée de l'agent leur suffit.

Charger ce Skill quand :
- l'utilisateur demande *comment* ou *pourquoi* Git se comporte ainsi ;
- il faut choisir entre des commandes proches (reset / restore / revert, fetch / pull, merge / rebase) **sans opération à préparer** ;
- le dépôt présente une particularité (worktrees, sous-modules, sparse, LFS, shallow, HEAD détaché inexpliqué) ;
- une commande dépend de la version de Git, de l'OS ou du shell.

Ne pas le charger pour une question à réponse immédiate, ni « en plus » d'un autre Skill quand l'état du dépôt est ordinaire.

**Référence avancée** : `reference-avancee.md`, dans le même dossier que ce fichier, contient les §7 à §10 (types de dépôts et fonctionnalités optionnelles, configuration, inspection approfondie, shells, portabilité et versions de Git). La lire avec l'outil Read **seulement** si la question porte sur l'un de ces sujets.

## 2. Le modèle de données

### 2.1 Les objets
Git est une base clé-valeur adressée par contenu. Quatre types d'objets, tous **immuables** :

| Objet | Contenu | Commande d'inspection |
|---|---|---|
| blob | contenu brut d'un fichier (sans nom ni droits) | `git cat-file -p <sha>` |
| tree | liste `mode type sha nom` (un répertoire) | `git ls-tree <tree-ish>` |
| commit | tree racine, parent(s), auteur, committer, message | `git cat-file -p <commit>` |
| tag annoté | objet cible, nom, tagger, message, signature éventuelle | `git cat-file -p <tag>` |

- `git cat-file -t <obj>` donne le type, `-s` la taille, `-e` teste l'existence (code retour).
- L'identifiant est un SHA-1 (ou SHA-256 si le dépôt a été créé avec `--object-format=sha256` : `git rev-parse --show-object-format`). Ne jamais supposer 40 caractères dans un script ; utiliser `git rev-parse` pour normaliser.
- Un commit ne contient **pas** de diff : c'est un instantané complet. Les diffs sont calculés à la demande entre deux trees. Conséquences : les « renommages » sont détectés par heuristique (similarité, `-M`), un cherry-pick est un *merge à trois voies* et pas l'application d'un patch stocké.
- Modifier un commit (amend, rebase, filter) crée **de nouveaux objets** avec de nouveaux SHA ; les anciens restent dans la base tant qu'ils sont référencés (reflog) ou que `gc` ne les a pas supprimés. C'est le fondement de toute récupération (`git-recovery`).

### 2.2 Les références
Une référence est un nom qui pointe vers un objet :

| Référence | Rôle |
|---|---|
| `refs/heads/<b>` | branche locale |
| `refs/remotes/<remote>/<b>` | branche de suivi distante (copie locale de l'état du remote au dernier fetch ; **jamais** modifiée par un commit local) |
| `refs/tags/<t>` | tag (léger = pointe un commit ; annoté = pointe un objet tag) |
| `refs/stash` | pile des stashes (les entrées sont dans son reflog) |
| `HEAD` | référence symbolique vers la branche courante, ou SHA directement (HEAD détaché) |
| `ORIG_HEAD` | ancienne position sauvegardée par reset, merge, rebase, etc. |
| `FETCH_HEAD` | résultat du dernier fetch |
| `MERGE_HEAD`, `CHERRY_PICK_HEAD`, `REVERT_HEAD`, `REBASE_HEAD` | présents pendant une opération en cours |
| `AUTO_MERGE` | arbre de la fusion automatique avec marqueurs pendant un conflit (stratégie ort, versions récentes ; tester `git rev-parse -q --verify AUTO_MERGE`) : `git diff AUTO_MERGE` montre les modifications faites depuis |

- Ne **jamais** lire ou écrire les fichiers sous `.git/` directement pour connaître une référence : elles peuvent être dans `packed-refs` ou dans le format *reftable* (Git ≥ 2.45). Utiliser `git rev-parse`, `git for-each-ref`, `git symbolic-ref`, `git show-ref`.
- Pour connaître le chemin réel d'un fichier interne (worktrees, `$GIT_DIR` déplacé) : `git rev-parse --git-path MERGE_HEAD`.

### 2.3 Syntaxe des révisions (gitrevisions)
| Syntaxe | Sens |
|---|---|
| `HEAD~3` | 3e ancêtre en suivant le **premier** parent |
| `HEAD^2` | **second** parent (d'un merge) ; `HEAD^` = `HEAD^1` = `HEAD~1` |
| `@{u}` / `@{upstream}` | upstream de la branche courante ; `@{push}` = destination du push |
| `main@{2}` | position de `main` deux mouvements plus tôt (reflog **local**) |
| `HEAD@{1.hour.ago}` | position de HEAD il y a une heure (reflog) |
| `@{-1}` | branche précédemment extraite |
| `:/texte` | commit le plus récent dont le message contient `texte` |
| `rev:chemin` | blob/tree `chemin` dans `rev` ; `:chemin` = version de l'index |
| `:1:chemin` `:2:` `:3:` | stage base / ours / theirs pendant un conflit |
| `rev^{tree}`, `tag^{}` | « épluche » jusqu'au tree / jusqu'à l'objet non-tag |
| `A^!` | le commit A seul (A exclu de ses parents) |

**PowerShell** : `@{` y introduit une table de hachage ; toujours citer : `git show 'HEAD@{1}'`, `git reflog show 'main@{0}'`. Dans `cmd.exe`, `^` est le caractère d'échappement : écrire `HEAD~1` ou `"HEAD^"`.

### 2.4 Parents, historique et graphe
- Commit racine : 0 parent. Commit normal : 1. Merge : ≥ 2 (le **premier parent** est la branche sur laquelle on était).
- `git log --first-parent` suit l'histoire « principale » d'une branche qui intègre par merges.
- *Atteignable* : un commit est dans une branche s'il est ancêtre de sa pointe. `git merge-base --is-ancestor A B` (code retour 0 = oui).
- `git branch --contains <c>` / `git tag --contains <c>` : quelles branches/tags contiennent un commit.

## 3. Les trois zones et le déplacement des données

```
 working tree  --git add-->  index (staging)  --git commit-->  HEAD (branche)
      ^                         |    ^                            |
      |--- git restore <p> -----|    |--- git restore --staged <p>|
      |<------------- git restore --source=<rev> --staged --worktree <p>
```

| Commande | HEAD/branche | Index | Working tree | Historique réécrit ? |
|---|---|---|---|---|
| `git restore <p>` | — | — | écrasé depuis l'index | non (mais modifications non indexées **perdues**) |
| `git restore --staged <p>` | — | remis comme HEAD | — | non |
| `git reset --soft X` | déplacée sur X | — | — | oui (si commits abandonnés) |
| `git reset [--mixed] X` | déplacée | remis comme X | — | oui |
| `git reset --keep X` | déplacée | remis | mis à jour, **refuse** si une modification locale serait perdue | oui |
| `git reset --hard X` | déplacée | remis | **écrasé** | oui + perte locale |
| `git reset -- <p>` | — | `<p>` remis comme HEAD | — | non |
| `git revert C` | nouveau commit qui annule C | | | **non** (ajoute) |
| `git checkout <b>` / `git switch <b>` | HEAD change de branche | mis à jour | mis à jour, modifications locales transportées ou refus | non |
| `git checkout -- <p>` | — | — | écrasé depuis l'index | non (perte locale) |

Règles qui en découlent :
- **revert** = sûr pour un historique partagé ; **reset** = réservé à un historique non publié.
- Préférer `reset --keep` à `reset --hard` dès qu'il s'agit de déplacer une branche : il protège les modifications locales.
- Une modification jamais indexée ni commitée n'existe **que** dans le working tree : rien dans Git ne permet de la récupérer après `restore`, `checkout --`, `reset --hard` ou `clean`.
- Une modification indexée puis perdue existe encore comme *blob orphelin* (sans nom de fichier) : `git fsck --lost-found` (voir `git-recovery`).

## 4. Branches, remotes, upstream, refspecs

- `git fetch` met à jour `refs/remotes/*` (et `FETCH_HEAD`) : ce sont des références locales, donc ce n'est **pas** une lecture seule (mode Préparation de l'agent) ; il ne touche ni les branches locales ni le working tree (sauf refspec explicite `src:dst` vers une branche locale).
- `git pull` = `git fetch` + `git merge` (ou `git rebase` si `pull.rebase=true` ou `--rebase`). Comportement dépendant de la configuration (`pull.rebase`, `pull.ff`) : l'agent **ne lance pas `pull`** ; il fait `fetch`, analyse, puis propose explicitement merge ou rebase.
- `git push <remote> <src>:<dst>` met à jour une branche distante ; refusé s'il n'est pas fast-forward, sauf force.
- Refspec : `[+]<src>:<dst>`. Le `+` autorise une mise à jour non fast-forward (= force pour cette référence). Exemple de configuration : `fetch = +refs/heads/*:refs/remotes/origin/*`.
- Upstream : `git rev-parse --abbrev-ref '@{u}'` ; avance/retard : `git rev-list --left-right --count '@{u}...HEAD'` (gauche = en retard, droite = en avance). `git status -sb` affiche `[ahead N, behind M]` **par rapport au dernier fetch** : sans fetch récent ces chiffres peuvent être faux.
- Force push : `--force` écrase sans condition ; `--force-with-lease=<ref>:<sha attendu>` refuse si le remote a bougé depuis ; `--force-if-includes` (Git ≥ 2.30) vérifie en plus que l'état distant a été intégré localement. Un `--force-with-lease` **sans valeur** est affaibli par un fetch en arrière-plan (IDE) qui met à jour la référence de suivi.
- Plusieurs remotes (`origin`, `upstream`, `fork`…) : toujours nommer explicitement le remote ; `git remote -v` (masqué, cf. agent §5) et `git branch -vv` avant toute opération.

## 5. Concepts d'intégration

- **Fast-forward** : la branche cible est ancêtre de la source ; la référence avance simplement, aucun commit n'est créé.
- **Merge base** : meilleur ancêtre commun (`git merge-base A B`). Plusieurs bases possibles après des merges croisés (*criss-cross*) : `git merge-base --all A B` ; la stratégie ort fusionne alors récursivement les bases.
- **Three-way merge** : pour chaque fichier, comparer base→ours et base→theirs ; un conflit apparaît quand les deux côtés modifient la même zone différemment.
- **Merge vs rebase** : le merge préserve l'historique réel et crée un commit à deux parents ; le rebase recrée les commits (nouveaux SHA) sur une autre base et produit un historique linéaire. Détails, conséquences et procédures : `git-integration`.

## 6. HEAD détaché

Cause : `git checkout <sha|tag|origin/x>`, rebase ou bisect en cours, sous-module. Les commits faits en HEAD détaché ne sont référencés par **aucune branche** : en changeant de branche, ils ne sont plus visibles que dans le reflog de HEAD.

Avant de quitter un HEAD détaché contenant des commits utiles : `git branch sauvegarde/<nom> HEAD`. Vérifier d'abord si un rebase/bisect est en cours (`git status` l'indique ; détail : §9 de `reference-avancee.md`) : dans ce cas HEAD détaché est **normal** et il ne faut pas « réparer ».

## 7. Types de dépôts et fonctionnalités optionnelles → `reference-avancee.md` §7

Bare, worktrees, sous-modules, sparse checkout, clones superficiels ou partiels, Git LFS, hooks : détection et points d'attention. Ne jamais présumer qu'une de ces fonctionnalités est utilisée : la détecter.

## 8. Configuration → `reference-avancee.md` §8

Portées, lecture **masquée** de la configuration complète, clés qui changent le comportement des opérations. Modifier la configuration exige une confirmation ; pour une seule commande, préférer `git -c clé=valeur <commande>`.

## 9. Inspection approfondie → `reference-avancee.md` §9

Version, emplacement, worktrees, remotes masqués, graphe complet, détection d'une opération en cours par `git rev-parse --git-path`.

## 10. Environnement, shells et portabilité → `reference-avancee.md` §10

Éditeur et pager non interactifs, pièges de PowerShell 5.1 (`2>&1`, `$LASTEXITCODE`, `@{`), encodage, fins de ligne, casse, équivalents des commandes Unix, fonctionnalités selon la version de Git.

## 11. Erreurs fréquentes de raisonnement

- Croire que `origin/main` est l'état actuel du serveur : c'est l'état au **dernier fetch**.
- Confondre `HEAD~2` (grand-parent par premier parent) et `HEAD^2` (second parent).
- Croire qu'un commit « disparu » est supprimé : il est presque toujours dans le reflog.
- Croire que le reflog est partagé : il est **local** à chaque clone (et à chaque worktree pour HEAD), jamais poussé.
- Croire que `git stash` sauvegarde tout : sans `-u`, les fichiers non suivis restent ; les fichiers ignorés ne sont jamais inclus sans `-a`.
- Croire que `git diff` montre tout : sans argument il compare working tree et **index** ; `git diff --cached` compare index et HEAD ; `git diff HEAD` compare working tree et HEAD.

## 12. Critères de fin

Pour une explication : le mécanisme est décrit exactement, avec la commande et ses conséquences. Pour un diagnostic : l'agent peut énoncer, à partir de sorties réellement observées, ce que la question demande (branche courante et SHA, upstream et écart, modifications indexées / non indexées / non suivies, opération en cours, particularités du dépôt, version de Git) — ou indiquer explicitement ce qui n'a pas pu être déterminé.
