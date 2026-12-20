# git-analysis — Bisect et revue d'historique

Complément de `SKILL.md`, à lire seulement pour une session `git bisect` (§7) ou une revue de qualité d'historique (§8). Les numéros de section sont ceux de `SKILL.md`.

## 7. Diagnostic de régression et `git bisect`

### 7.1 Stratégie
1. Reproduire : un test, une commande ou un scénario **déterministe** qui distingue « bon » et « mauvais ». S'il est instable (réseau, horloge, données), le rendre déterministe ou bisect donnera un faux coupable.
2. Bornes : un commit mauvais connu (souvent HEAD) et un commit bon connu (tag de version, déploiement précédent) **vérifiés** tous les deux avec le même test.
3. Avant bisect, souvent plus rapide : `git log --oneline bon..mauvais -- <zone suspecte>`, `git log -S`/`-G` sur le symbole fautif (`SKILL.md` §6).
4. Bisect déplace HEAD et modifie le working tree : working tree propre exigé, confirmation requise. **Recommandé** : l'isoler dans un worktree temporaire pour ne pas toucher l'espace de travail de l'utilisateur :
   ```
   git worktree add --detach ../bisect-tmp <mauvais>
   ```

### 7.2 Session
```
git bisect start <mauvais> <bon>               # ou: start ; bisect bad ; bisect good <sha>
git bisect run <commande-de-test>              # automatique
git bisect good|bad|skip                       # manuel
git bisect log                                 # garder la trace (fichier via l'outil Write si besoin ; rejouable avec git bisect replay <fichier>)
git bisect reset                               # FIN OBLIGATOIRE : revient à la branche d'origine
```
Codes de retour pour `bisect run` : 0 = bon ; 1–124, 126, 127 = mauvais ; **125 = impossible à tester (skip)** ; ≥ 128 (ou signal) = interrompt la session. Une compilation qui échoue doit retourner 125, pas 1. Sous Windows, un script PowerShell : `git bisect run powershell -NoProfile -File test.ps1` (le script fait `exit <code>` ; non exécuté dans ce projet).

Options : `--first-parent` (≥ 2.29, ne teste que les commits de la ligne principale), `--term-old/--term-new` (ex. `fast`/`slow` pour une régression de performance), `git bisect skip <plage>`, `git bisect visualize --oneline`.

### 7.3 Interpréter
Le résultat est « le premier commit mauvais **selon ce test** ». Vérifier en lisant le commit, en testant son parent et lui-même, et en considérant les commits non testables (skip) adjacents. Un merge désigné comme coupable signifie souvent une interaction entre deux branches (conflit sémantique).

## 8. Revue de commits et qualité de l'historique

Détecteurs (à adapter au projet, résultats à présenter comme **signaux**) :

| Problème | Détection |
|---|---|
| Commit trop gros | `git log --shortstat --format='%h %s' A..B` (seuils à relativiser : fichiers générés, renommages) |
| Plusieurs sujets | répertoires/couches sans rapport, message en « et », mélange refactor + fonctionnalité + formatage |
| Changements accidentels | `git diff --check` (espaces, marqueurs), diff qui disparaît avec `-w` ou `--ignore-cr-at-eol`, changements de mode, `console.log`/`var_dump`/`dd(`/`print(`/`debugger` : `git diff A...B -G'console\.log|var_dump|dd\(|debugger'` |
| Fichiers générés/temporaires | `git diff --name-only A...B` filtré sur `node_modules/`, `vendor/`, `dist/`, `build/`, `*.log`, `.DS_Store`, `Thumbs.db`, `.idea/`, `.vscode/`, `*.pyc`, `coverage/`, `*.orig`, `*.rej`, `*.swp` ; vérifier `.gitignore` avec `git check-ignore -v <f>` |
| Gros binaires | `git diff --numstat` (`-  -` = binaire), `git cat-file -s <rev>:<f>` |
| Secrets | `git diff A...B -G'(AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----|ghp_[A-Za-z0-9]{36}|xox[baprs]-|(password|passwd|secret|api[_-]?key|token)\s*[:=])' --name-only`, fichiers `.env`, `*.pem`, `id_rsa` |
| Dépendances non justifiées | diff des manifestes/lockfiles sans mention dans le message ; montées de version majeures ; nouvelles sources de paquets |
| Migrations dangereuses | `DROP TABLE/COLUMN`, renommage de colonne, `NOT NULL` sans défaut sur table existante, changement de type, suppression d'index unique, migration sans `down`, données modifiées en masse |
| Changements incompatibles | signatures publiques, routes/API, formats sérialisés, schémas d'événements, variables d'environnement renommées |

**Secrets** : ne jamais recopier la valeur dans le rapport (masquer : `AKIA…XYZ`). Un secret **poussé** doit être considéré comme compromis : la première action est sa révocation/rotation ; réécrire l'historique ne suffit pas (clones, caches, forks) et c'est une opération réservée à l'humain (`filter-repo` est bloqué par le hook).

**Messages de commit** : détecter la convention réelle avant de proposer quoi que ce soit :
```
git log --format=%s -50
```
(Conventional Commits `type(scope): …`, gitmoji, préfixe de ticket `[ABC-123]`, langue, impératif, longueur). Proposer des messages **dans cette convention**. Ne pas imposer Conventional Commits. Un bon message dit quoi **et pourquoi**, et mentionne les effets non évidents.

**Découpage proposé** : regrouper par intention (refactor sans changement de comportement / fonctionnalité / tests / formatage / dépendances). Mise en œuvre sans outil interactif (branche personnelle, confirmation) : `git reset --soft HEAD~1` (ou `edit` en rebase), puis `git restore --staged .`, puis `git add <fichiers>` + commit par groupe ; pour séparer des hunks d'un même fichier : lire `git diff -- f`, créer avec l'outil Write un `hunk.patch` hors du dépôt ne contenant que l'en-tête et les hunks voulus, puis `git apply --cached --check hunk.patch` et `git apply --cached hunk.patch`. Proposer `git add -p` à l'utilisateur s'il préfère le faire lui-même.
