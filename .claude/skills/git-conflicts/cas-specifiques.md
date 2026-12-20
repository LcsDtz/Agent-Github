# git-conflicts — Cas spécifiques

Complément de `SKILL.md`, à lire seulement pour le type de conflit concerné. Les numéros de section sont ceux de `SKILL.md` ; `$B` désigne la base commune (`SKILL.md` §4, étape 2).

## 5.5 Binaires et Git LFS
Aucune fusion textuelle possible. Inspecter (`git ls-files -u`, tailles `git cat-file -s :2:f`), comprendre la provenance (fichier source ? généré ?). Options : régénérer depuis les sources fusionnées (préférable pour un artefact), choisir une version **en le justifiant** (`git checkout --ours -- f` / `--theirs`, puis `git add f`), ou demander à l'auteur d'un des côtés. Avec LFS le conflit porte sur le **pointeur** ; `git lfs` doit être installé pour récupérer les deux contenus.

## 5.6 Fichiers de configuration (JSON, YAML, TOML, INI, .env.example, XML)
Combiner les clés ; attention aux clés renommées d'un côté et modifiées de l'autre, aux valeurs par défaut changées, aux virgules finales JSON, à l'indentation YAML. **Valider la syntaxe** après résolution avec un outil disponible dans le projet (parseur du langage, linter, `python -m json.tool f.json` si Python est présent). Ne jamais placer de secret réel dans un fichier versionné.

## 5.7 Dépendances et lockfiles
Résoudre le **manifeste** (`package.json`, `composer.json`, `pyproject.toml`, `Cargo.toml`, `Gemfile`, `go.mod`, `pom.xml`…) à la main : union des dépendances, et pour une même dépendance en deux versions, choisir la plus contraignante compatible avec les deux usages — et le dire. Puis **régénérer** le lockfile avec l'outil du projet plutôt que fusionner du texte généré :
`npm install --package-lock-only`, `yarn install --mode=update-lockfile` (Yarn ≥ 2), `pnpm install --lockfile-only`, `composer update --lock` (ou `composer update <paquets>`), `poetry lock --no-update` (Poetry < 2), `cargo update -w`, `bundle lock`, `go mod tidy`.
Ces commandes modifient des fichiers, utilisent parfois le réseau et peuvent mettre à jour d'autres versions : confirmation requise, et vérifier ensuite le diff du lockfile (`git diff --stat`, versions inattendues). Si l'outil n'est pas disponible, le signaler au lieu de bricoler le lockfile.

## 5.8 Migrations de base de données
Risque élevé : une migration déjà appliquée en production ne doit **jamais** être modifiée ni renumérotée.
- Conflit textuel dans une migration : quasi toujours une erreur de processus ; identifier laquelle est publiée.
- Conflit **sans** conflit Git (le plus fréquent) : deux migrations parallèles avec le même numéro ou le même parent → Django : `makemigrations --check` puis `makemigrations --merge` ; Alembic : `alembic heads` (plusieurs têtes) puis `alembic merge` ; Rails : horodatages + `db/schema.rb` à régénérer ; Doctrine : versions par horodatage, vérifier `doctrine:migrations:status` ; Flyway : renuméroter seulement la migration non publiée.
- Vérifier l'ordre d'application et l'interaction des schémas (deux migrations modifiant la même table/colonne).
Les commandes de framework sont à proposer, pas à lancer sans confirmation (elles écrivent des fichiers, parfois en base).

## 5.9 Refactorisations simultanées
Un côté déplace/renomme/extrait du code, l'autre le modifie. Méthode : obtenir le patch fonctionnel de l'autre côté (`git diff $B theirs -- ancien_chemin`), le réappliquer **à la main dans la nouvelle structure**, puis vérifier qu'aucun appel à l'ancienne structure ne subsiste (`git grep`). Ne pas restaurer l'ancien fichier pour « faire passer » la modification.

## 5.10 Signatures de méthodes et interfaces
Ours change une signature (paramètre ajouté/renommé, type de retour, interface étendue) ; theirs ajoute de nouveaux appels ou implémentations avec l'ancienne. Souvent **aucun conflit textuel**. Après résolution : lister les symboles dont la signature a changé (`git diff $B ours -U0 | Select-String '^[-+].*(function|def|fn|public|interface)'` ou `grep -E`), puis `git grep -n "<symbole>"` dans le résultat fusionné pour trouver chaque appel/implémentation et le mettre en conformité. Compiler / type-checker.

## 5.11 Sous-modules
Conflit sur un SHA de sous-module : décider quel commit du sous-module retenir (souvent le plus récent qui contient les deux, vérifiable dans le sous-module avec `git merge-base --is-ancestor`), puis `git add chemin-du-sous-module`.

## 6. Conflits sémantiques (non signalés par Git)

Git ne voit que des lignes. Combinaisons dangereuses sans conflit textuel : fonction renommée/supprimée d'un côté et appelée par du nouveau code de l'autre ; signature modifiée ; constante ou clé de configuration renommée ; deux migrations parallèles ; même clé d'enregistrement/route/ID ajoutée deux fois ; hypothèse modifiée (validation, unité, fuseau horaire) dont dépend le nouveau code ; tests modifiés d'un côté qui ne couvrent plus le code de l'autre.

Détection :
```
B=$(git merge-base A B_)
git diff --name-only $B A ; git diff --name-only $B B_   # fichiers touchés de chaque côté : en faire l'intersection
git diff $B A -U0 | grep -E '^-' | grep -E '(def|function|fn|class|interface|const) '   # symboles supprimés/modifiés par A
git grep -n "<symbole>" B_                                                       # encore utilisés par B ?
```
(PowerShell : `Compare-Object`/`Select-String` ; ces listes se lisent dans la sortie, sans redirection vers un fichier — le hook refuse `>`.) Puis compilation, type-check, tests, lint. Présenter ces constats comme **risques** ou **hypothèses** tant qu'aucun test ne les confirme.

## 8. Outils

- **`git mergetool`** : lance un outil (souvent graphique) configuré par `merge.tool`. Inutilisable par l'agent sans terminal ; le proposer à l'utilisateur. Peut laisser des fichiers `*.orig` (`mergetool.keepBackup`).
- **`git checkout -m -- f`** : recrée le conflit du fichier (écrase son contenu actuel).
- **rerere** (`rerere.enabled`) : réutilise des résolutions enregistrées. Utile pour des rebases répétés, dangereux si une mauvaise résolution a été enregistrée : vérifier `git rerere diff`, `git rerere remaining` ; oublier une résolution : `git rerere forget chemin`. Indiquer à l'utilisateur quand une résolution provient de rerere (« Resolved 'f' using previous resolution »).
- **Stratégies** : `-X ours` / `-X theirs` ne tranchent que les **hunks en conflit** (les autres changements des deux côtés sont conservés) ; `-s ours` **ignore totalement** l'autre branche (seul l'historique est fusionné). `git checkout --ours/--theirs -- f` prend un fichier entier d'un côté. À n'utiliser qu'avec justification par fichier (fichier généré régénéré ensuite, vendor, etc.).
- **Pilotes de merge** (`.gitattributes` : `merge=union`, `merge=binary`, pilote personnalisé `merge.<nom>.driver`) : `union` concatène les deux côtés sans marqueur — acceptable pour un changelog, dangereux pour du code.

## 10. Exemple complet (signature + nouvel appel)

- Base : `def send(msg)`. Ours (main) : `def send(msg, retries=3)` et tous les appels mis à jour. Theirs (feature) : ajoute `notify.py` qui appelle `send(msg)` et modifie le corps de `send` pour journaliser.
- Conflit textuel dans `send` (corps modifié des deux côtés) ; **aucun** conflit dans `notify.py`.
- Intentions : ours ajoute des tentatives ; theirs ajoute la journalisation et un nouvel appelant.
- Résolution : garder la signature d'ours, intégrer la journalisation de theirs dans la boucle de tentatives (journaliser chaque tentative ? une seule fois ? → choix à expliciter). `notify.py` fonctionne grâce à la valeur par défaut — à vérifier avec `git grep -n "send("`.
- Vérifications : marqueurs, tests de `send` et `notify`, et signaler l'hypothèse « la journalisation par tentative est acceptable ».
