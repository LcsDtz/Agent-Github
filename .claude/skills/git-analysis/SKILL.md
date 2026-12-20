---
name: git-analysis
description: Analyse les changements et l'historique sans les modifier - contenu et risques d'un ou plusieurs commits, fichiers modifiés, comparaison de branches (.. vs ..., merge-base, commits propres à chaque côté), histoire d'un fichier ou d'une ligne (blame, log -S/-G/-L, --follow), recherche du commit responsable d'une régression (bisect), revue de qualité d'historique (commits mélangés, secrets, fichiers générés, dépendances, migrations, messages de commit) et rapport de Pull Request. Ne pas charger pour préparer ou exécuter merge, rebase, cherry-pick ou revert (git-integration, éventuellement après l'analyse), pour un conflit en cours (git-conflicts), pour retrouver un commit ou une branche perdus (git-recovery), ni pour expliquer une commande (git-fundamentals).
---

# git-analysis — Comprendre les changements et l'historique

## 1. Objectif et règle d'or

Produire des analyses compréhensibles par un développeur qui n'a pas suivi les commits, en séparant toujours :

| Étiquette | Sens | Exemple |
|---|---|---|
| **Fait** | observé dans une sortie de commande | « `a1b2c3` supprime `validate_email()` de `users.py` » |
| **Risque** | conséquence plausible d'un fait | « les appelants de `validate_email()` hors de ce commit casseront » |
| **Hypothèse** | interprétation non vérifiée | « la suppression semble volontaire (remplacée par `EmailField`) » |
| **À vérifier** | action qui confirmerait/infirmerait | « `git grep -n validate_email` sur la branche cible ; lancer les tests users » |

Ne jamais présenter une hypothèse comme un bug confirmé. Ne jamais citer un SHA, un fichier ou une sortie qui n'a pas été observé. Ce Skill est en lecture seule (mode Analyse), sauf trois commandes de mode Préparation à annoncer : `git fetch` (met à jour `refs/remotes`), `git merge-tree --write-tree` (crée des objets) et `git bisect` (§7, déplace HEAD). Ne jamais rediriger une sortie vers un fichier (`>`, `Out-File`) : le hook le refuse ; si un fichier est utile, le créer avec l'outil Write.

**Bisect et revue** : `bisect-et-revue.md`, dans le même dossier que ce fichier, détaille une session `git bisect` complète (§7) et la revue de qualité d'un historique (§8 : secrets, fichiers générés, migrations, messages, découpage). Le lire avec l'outil Read **seulement** pour l'une de ces tâches.

## 2. Plages : `..` et `...` (sémantique documentée de Git)

| Expression | Avec `git log` | Avec `git diff` |
|---|---|---|
| `A..B` | commits atteignables depuis B mais pas depuis A (« ce que B a de plus ») | **identique à `git diff A B`** : différence entre les deux pointes (inclut, inversés, les changements propres à A) |
| `A...B` | différence symétrique : commits de A **ou** de B mais pas des deux | `git diff $(git merge-base A B) B` : **seulement ce que B a changé** depuis l'ancêtre commun |
| `--left-right A...B` | marque `<` (côté A) et `>` (côté B) | — |

Conséquences pratiques :
- « Que va apporter `feature` à `main` ? » → `git log main..feature` et `git diff main...feature`.
- « En quoi les deux pointes diffèrent-elles maintenant ? » → `git diff main feature`.
- `git diff main..feature` affiche aussi comme « supprimé » tout ce que `main` a reçu depuis la divergence : erreur d'interprétation classique.
- Avancement : `git rev-list --left-right --count main...feature` → `<en retard> <en avance>`.
- `--cherry-pick` / `--cherry-mark` avec `...` éliminent/marquent les commits équivalents (même patch, SHA différent, ex. après cherry-pick).
- Si les branches n'ont pas d'ancêtre commun, `...` échoue : vérifier `git merge-base A B`. Plusieurs bases (merges croisés) : `git merge-base --all A B`.

## 3. Analyser un commit

```
git show --stat --summary --format=fuller <c>     # auteur/committer, dates, fichiers, créations/suppressions/modes
git show -M -C <c>                                # détection renommages/copies
git show <c> -- <chemin>                          # un fichier
git show --word-diff <c> -- <chemin>              # changements intra-ligne
git diff-tree --no-commit-id --name-status -r -M <c>   # liste machine-lisible
git cat-file -p <c>                               # parents, tree, signature
git show -w <c>                                   # en ignorant les espaces (repérer le vrai changement)
```
Commit de merge : `git show <m>` n'affiche que les zones résolues différemment des deux parents (combined diff) ; `git show --first-parent <m>` (ou `git diff <m>^1 <m>`) = ce que le merge apporte ; `git show --remerge-diff <m>` (≥ 2.36) = résolution manuelle des conflits.

Grille de lecture :
1. **But déclaré** (message, ticket) vs **contenu réel** : tout fichier sans rapport avec le but est à signaler.
2. Changements fonctionnels : conditions, valeurs par défaut, gestion d'erreurs, ordre des opérations, requêtes, permissions, formats de données.
3. Suppressions : code, validations, tests, logs, contrôles d'accès. Une suppression de test avec modification du code testé est un signal fort.
4. Interfaces : signatures publiques, routes, schémas, événements, variables d'environnement, CLI → impact hors du commit (`git grep -n <symbole>`).
5. Cohérence multi-fichiers : modèle modifié sans migration, migration sans modèle, code sans test, config ajoutée dans un environnement seulement, doc/CHANGELOG non mis à jour si la convention l'exige.
6. Changements non évidents : renommage + modification dans le même commit, changement de mode (`old mode 100644 / new mode 100755`), fins de ligne (diff massif disparaissant avec `--ignore-cr-at-eol`), encodage.
7. Changement incomplet : TODO/FIXME ajoutés, branches de code mortes, fonctionnalité partiellement câblée.

## 4. Analyser plusieurs commits

```
git log --oneline --reverse A..B
git log --stat --reverse A..B
git log --format='%h %an %ad %s' --date=short A..B
git log --first-parent --oneline A..B              # seulement les intégrations sur la ligne principale
git diff --stat A...B                              # effet cumulé
```
Construire la carte : quels commits touchent quels fichiers (`git log --name-only --format='--%h %s' A..B`), lesquels dépendent l'un de l'autre (même fichier, symbole introduit puis utilisé), lesquels se compensent (ajout puis retrait), lesquels sont des correctifs d'un commit précédent de la série. Signaler les commits qui ne compilent probablement pas isolément (important pour bisect et cherry-pick).

## 5. Comparer deux branches (rapport type)

Procédure :
```
git fetch <remote>                                  # seulement si des refs distantes sont concernées (Préparation, à annoncer)
git merge-base A B ; git merge-base --all A B
git rev-list --left-right --count A...B
git log --oneline --left-right --cherry-mark A...B
git diff --name-status A...B                        # ce que B a changé (A/M/D/R)
git diff --name-status B...A                        # ce que A a changé
git diff --stat A B                                 # écart actuel entre pointes
git merge-tree --write-tree --name-only --messages A B   # conflits prévus (>= 2.38) ; crée des objets seulement : à annoncer
git branch -a --contains <sha>                      # où se trouve un commit
```
Puis, pour les fichiers sensibles : manifestes de dépendances, configuration, migrations, signatures publiques (`git diff A...B -- <fichier>`).

Rapport :
```
## Comparaison A ↔ B (base commune <sha court>, <date>)
- Commits propres à A : N (liste courte) — propres à B : M
- Équivalents (cherry-pick) : …
### Ce que B apporte
- Ajoutés / supprimés / modifiés / renommés : …
- Changements fonctionnels : …
- Signatures/API modifiées : …   Configuration : …   Dépendances : …   Migrations : …
### Ce que A a reçu depuis la divergence (pertinent pour l'intégration)
### Conflits prévus (merge-tree) et zones touchées des deux côtés
### Risques de compatibilité (Faits / Risques / Hypothèses / À vérifier)
```

## 6. Trouver l'origine d'une modification

| Question | Commande | Remarques |
|---|---|---|
| Qui a écrit cette ligne ? | `git blame -w -M -C -L 40,60 -- f` | `-w` ignore les espaces ; `-M`/`-C` suivent les déplacements/copies (`-C -C -C` : tous commits) ; `--ignore-rev <sha>` / `--ignore-revs-file .git-blame-ignore-revs` pour sauter un reformatage |
| Avant ce commit ? | `git blame <sha>^ -- f` | remonter commit par commit |
| Quand ce texte est-il apparu/disparu ? | `git log -S'texte' --oneline -- f` | « pickaxe » : commits qui **changent le nombre d'occurrences** ; ne voit pas un simple déplacement |
| Quels commits touchent des lignes qui matchent ? | `git log -G'regex' --oneline` | regex sur les lignes ajoutées/supprimées : voit aussi les déplacements et modifications de la ligne |
| Histoire d'une fonction | `git log -L :nomFonction:f` / `git log -L 40,60:f` | nécessite un langage reconnu par le diff driver pour `:fonction:` |
| Histoire d'un fichier renommé | `git log --follow --oneline -- f` | un seul fichier ; heuristique de renommage |
| Quand ce fichier a été supprimé ? | `git log --diff-filter=D --oneline -- f` | puis `git show <sha>^:f` pour le contenu |
| Par message / auteur / date | `git log --grep=… -i`, `--author=`, `--since= --until=` | `--all` pour chercher dans toutes les refs |

`-S` + `--pickaxe-regex` accepte une regex ; `--pickaxe-all` montre tout le commit et pas seulement le fichier concerné. Sous PowerShell, citer les motifs avec des apostrophes.

## 7. Diagnostic de régression et `git bisect`

Commencer par le moins coûteux : `git log --oneline bon..mauvais -- <zone suspecte>` et `git log -S`/`-G` sur le symbole fautif (§6) suffisent souvent à désigner le commit. Lire alors le commit candidat (§3) et le présenter comme **hypothèse** tant qu'un test ne l'a pas confirmé.

Si une session `git bisect` est nécessaire (test déterministe, bornes bon/mauvais vérifiées, worktree temporaire, `bisect run` et ses codes de retour — 125 = non testable —, `bisect reset` obligatoire, interprétation) : lire `bisect-et-revue.md` §7. Bisect déplace HEAD : mode Préparation, confirmation requise.

## 8. Revue de commits et qualité de l'historique → `bisect-et-revue.md` §8

Détecteurs (commits trop gros ou mélangés, changements accidentels, fichiers générés, binaires, **secrets**, dépendances, migrations dangereuses, changements incompatibles), convention des messages de commit, découpage d'un commit sans outil interactif. Règle qui s'applique toujours : ne jamais recopier un secret (masquer `AKIA…XYZ`) ; un secret poussé est compromis et doit d'abord être révoqué.

## 9. Rapport de Pull Request

Basé uniquement sur des sorties observées (`git log <cible>..<b>`, `git diff <cible>...<b>`).

```
Titre : <convention du dépôt ; quoi + portée>
## Résumé
<2-4 phrases : problème, solution, impact utilisateur>
## Changements principaux
- <changement> (`<sha court>`, fichiers clés)
## Fichiers / fonctionnalités impactés
## Breaking changes
<aucun | liste précise + migration nécessaire>
## Risques et points d'attention pour la revue
<Faits / Risques / Hypothèses>
## Tests
- Exécutés : <commande exacte + résultat observé> | « Aucun test exécuté par l'agent »
- À effectuer : <liste>
## Notes de déploiement (migrations, configuration, ordre)
```
Ne jamais écrire « testé », « tous les tests passent » ou cocher une case sans exécution observée dans cette session.

## 10. Erreurs fréquentes

`git diff A..B` lu comme « ce que B apporte » ; conclure sur `origin/x` sans fetch ; blame sans `-w -M` sur du code déplacé/reformaté ; `-S` pour un déplacement (utiliser `-G`) ; bisect avec un test instable ou sans `reset` final ; rapport qui affirme un bug à partir d'une lecture de diff ; secrets recopiés en clair ; message de commit imposé dans une convention étrangère au dépôt.

## 11. Critères de fin

Chaque affirmation est rattachée à une commande exécutée ; faits, risques, hypothèses et vérifications à faire sont séparés ; les plages utilisées sont explicites (`..` / `...`) ; pour bisect, la session est terminée (`git bisect reset`) et le worktree temporaire signalé ; le rapport est lisible sans connaître l'historique.
