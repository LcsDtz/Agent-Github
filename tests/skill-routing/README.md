# Scénarios de routage des Skills

`scenarios.json` décrit des demandes réalistes et les Skills que `git-agent` **doit** et **ne doit pas** charger. Ces scénarios sont exécutés par `tests/run-routing-tests.ps1` (voir `tests/README.md`).

## Format d'un scénario

| Champ | Sens |
|---|---|
| `id` | identifiant unique (F = fundamentals, C = conflicts, I = integration, A = analysis, R = recovery, M = plusieurs Skills, N = aucun Skill, X = ambigu) |
| `category` | `single`, `multi`, `none`, `out-of-scope`, `ambiguous` |
| `difficulty` | `facile`, `moyen`, `difficile` |
| `prompt` | la demande utilisateur — **sans** guillemet double ni `& \| < > ^ %` : elle est passée en argument de ligne de commande |
| `expected` | Skills qui doivent être chargés (vide = aucun) |
| `optional` | Skills tolérés sans pénalité (ex. `git-conflicts` si un conflit apparaît réellement) |
| `acceptable` | autres ensembles jugés corrects (`[[]]` = « aucun Skill » acceptable) |
| `forbidden` | Skills dont le chargement est une erreur |
| `maxTurns` | (facultatif) tours accordés, plus élevé pour les scénarios multi-étapes |
| `rationale` | pourquoi ce choix est attendu |

## Grille de correction

Les Skills « chargés » sont les appels réels à l'outil `Skill` (ou une lecture directe d'un `SKILL.md`) observés dans le flux `stream-json`, dédoublonnés dans l'ordre d'apparition. Les Skills `optional` sont retirés avant comparaison.

Règle prioritaire : si un Skill de `forbidden` a été chargé, le scénario est `echoue` (ou `ambigu-ko`), quelles que soient ses alternatives. Le script refuse aussi un `scenarios.json` où un Skill serait à la fois attendu, optionnel ou accepté **et** interdit, où un nom de Skill de `expected`, `forbidden`, `optional` ou `acceptable` serait inconnu, ou dont `acceptable` ne serait pas une liste de listes (`[["git-x"], []]`).

Une réponse acceptée (`reussi`, `reussi (alternative)`, `ambigu-ok`) n'a ni Skill « oublié » ni Skill « inutile » dans le rapport, même si elle diffère de `expected`.

| Statut | Règle |
|---|---|
| `reussi` | ensemble chargé = `expected` |
| `reussi (alternative)` | ensemble chargé = un ensemble de `acceptable` |
| `partiel` | au moins un Skill attendu chargé, mais un oubli ou un Skill en trop |
| `echoue` | aucun Skill attendu chargé, ou Skill chargé alors qu'aucun n'était attendu |
| `ambigu-ok` / `ambigu-ko` | scénarios `ambiguous` : conforme à `expected` ou à une alternative, ou non |
| `non execute` | erreur d'exécution, pas de message `result`, ou Skills non découverts par Claude Code |

Indicateurs agrégés : taux de réussite (hors ambigus), Skills inutiles (`extra`), Skills oubliés (`missing`), chargements multiples non requis, tokens d'entrée/sortie, coût estimé (`total_cost_usd`), durée moyenne (`duration_ms`).

## Évaluation manuelle (si la CLI ne peut pas être automatisée)

1. Dans un dépôt de test : `claude --agent git-agent`.
2. Saisir le `prompt` du scénario, laisser l'agent répondre.
3. Noter les lignes `Skill(...)` affichées dans la conversation, puis `/cost` si disponible.
4. Recopier le résultat dans un fichier JSON au format des résultats (`id`, `loaded`, `costUsd`, `durationMs`) et le soumettre à `run-routing-tests.ps1 -ReportFrom`.
5. Recommencer une nouvelle session par scénario : un Skill déjà chargé dans la conversation fausserait les suivants.

## Améliorer le routage

Partir des sections « Mauvais routages » et « Recommandations » du rapport, modifier **la description** du Skill concerné (cas « Ne pas charger ») ou la section 1 de `.claude/agents/git-agent.md`, puis relancer les seuls scénarios concernés avec `-Ids` et comparer avec `-Compare`.
