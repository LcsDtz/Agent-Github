# git-integration — Opérations avancées

Complément de `SKILL.md`, à lire seulement pour l'opération concernée. Les numéros de section sont ceux de `SKILL.md` ; les prérequis communs (`SKILL.md` §3 : working tree propre, branche de sauvegarde, plan et confirmation) s'appliquent à tout ce qui suit.

## 4. Merge — stratégies, pilotes, message

**Stratégies** : `ort` (défaut depuis Git 2.34), `resolve`, `octopus` (≥ 3 têtes, refuse les conflits), `ours` (ignore le contenu de l'autre branche), `subtree`. **Options de stratégie** (`-X`) : `ours`/`theirs` (hunks en conflit seulement), `ignore-space-change`, `ignore-all-space`, `renormalize` (fins de ligne), `find-renames=<n>`, `diff-algorithm=histogram|patience`. Chaque usage de `-X ours|theirs` ou `-s ours` doit être justifié (cf. `git-conflicts` §8).

**Pilotes de merge** : `.gitattributes` (`*.lock merge=binary`, `CHANGELOG.md merge=union`) + `git config merge.<nom>.driver "<cmd> %O %A %B"` pour un pilote personnalisé. Un pilote mal choisi produit une fusion « propre » mais fausse.

**Message de merge** : suivre la convention du dépôt (`git log --merges --format=%s -20`). Contenu utile : ce qui est intégré, pourquoi, ticket, résumé des conflits résolus et choix faits.

## 5.2 Rebase interactif sans terminal

L'agent ne peut pas utiliser un éditeur. Deux techniques (non exécutées dans ce projet : toujours contrôler le résultat avec `range-diff`, `SKILL.md` §5.4 ; `GIT_SEQUENCE_EDITOR`, s'il est défini, a priorité sur `-c sequence.editor`) :

- Squash/fixup préparés par commits `fixup!` :
  ```
  git commit --fixup=<sha>                  # (ou --fixup=amend:<sha>, --fixup=reword:<sha>, Git >= 2.32)
  git -c sequence.editor=: rebase -i --autosquash <base>
  ```
  `:` (commande nulle du `sh` de Git) accepte la liste générée telle quelle.
- Liste écrite à l'avance (reorder, drop, reword, squash, edit) :
  ```
  git -c sequence.editor="cp '<chemin>/todo.txt'" rebase -i <base>
  ```
  Git appelle `cp '<todo.txt>' <fichier-todo>` ; le fichier préparé (créé avec l'outil Write, hors du dépôt) contient les lignes `pick <sha> <msg>`, `reword`, `squash`, `fixup`, `fixup -C`, `drop`, `edit`, `exec <cmd>`, `break`. Pour `reword`/`squash`, ajouter `-c core.editor=…` ou préférer : `edit` puis `git commit --amend -m "…"` puis `git rebase --continue`. Sous Windows, utiliser des `/` dans le chemin.

## 9. Backport

1. Identifier les commits : `git log --oneline --grep=<ticket> <branche-dev>`, `git log -S<symbole>`, PR d'origine.
2. Vérifier lesquels sont déjà dans la branche de maintenance : `git cherry -v <maint> <dev>`, `git branch -a --contains <sha>`.
3. Dépendances (`SKILL.md` §7) et différences de code entre branches (`git diff <maint> <dev> -- <fichiers>`) : le code ciblé existe-t-il dans la version maintenue ?
4. `git switch -c backport/<ticket>-<maint> <remote>/<maint>` puis `git cherry-pick -x …` (confirmation).
5. Adapter si nécessaire (commit séparé ou mention dans le message), tester sur la branche de maintenance, préparer une PR vers `<maint>`.

## 10. Réécriture locale ciblée

| But | Méthode (branche personnelle uniquement) |
|---|---|
| Corriger le dernier commit | `git commit --amend` (contenu) / `git commit --amend -m "…"` (message) |
| Corriger un commit ancien | `git commit --fixup=<sha>` puis autosquash (§5.2) |
| Renommer un message ancien | `--fixup=reword:<sha>` (≥ 2.32) + autosquash, ou todo `edit` |
| Réordonner / supprimer | todo préparé (§5.2) ; vérifier ensuite avec `range-diff` |
| Tout regrouper | `git reset --soft <base>` + commit |
| Découper un commit | `edit` dans le todo, `git reset HEAD~`, commits successifs par fichiers ; pour découper un fichier : patch partiel `git apply --cached <patch>` (voir `git-analysis` §8) |

## 11. Préparer la branche d'une Pull Request

1. Branche à jour par rapport à la cible : `git fetch`, `git log --oneline HEAD..<remote>/<cible>` (retard) ; mettre à jour par merge ou rebase selon la convention (`SKILL.md` §6), avec confirmation.
2. Historique propre si la convention l'exige (fixups intégrés, messages conformes).
3. Contenu analysé et rapport de PR rédigé avec `git-analysis` §9 (risques, tests, breaking changes) — sans inventer de test exécuté.
4. Push après confirmation : `git push -u <remote> <b>` (première publication).
