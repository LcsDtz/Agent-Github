# Rapport de routage des Skills - v2-rerun

Date : 2026-12-20T02:11:07 | Claude Code : 2.1.353 (Claude Code) | Modele : (defaut) | Agent : <agent-root>
Environnement : normal (58 Skills proposes au modele)

| Indicateur | Valeur |
|---|---|
| Scenarios | 3 (executes : 3, non executes : 0, tronques par --max-turns : 0) |
| Selections correctes (hors ambigus) | 2 / 2 (100 %) |
| Partielles / incorrectes | 0 / 0 |
| Ambigus acceptables / non acceptables | 1 / 0 |
| Skills inutiles (total) | 0 |
| Skills oublies (total) | 0 |
| Chargements multiples non requis | 0 |
| Tokens entree (y c. cache) / sortie | 508749 / 6540 |
| Cout estime total (total_cost_usd) | 0,7855 USD |
| Duree moyenne | 24 051 ms |

## Detail

| Id | Cat. | Statut | Attendu | Charge | Inutiles | Oublies | Interdits | Ref. lues | Tours | Tokens in/out | Cout | ms |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| M02 | multi | reussi | git-analysis, git-integration | git-analysis > git-integration |  |  |  |  | 10 | 191259/2090 | 0,2998 | 24617 |
| M03 | multi | reussi | git-analysis, git-integration | git-analysis > git-integration |  |  |  |  | 11 | 192383/2622 | 0,3129 | 26565 |
| X02 | ambiguous | ambigu-ok | git-fundamentals | (aucun) |  | git-fundamentals |  |  | 5 | 125107/1828 | 0,1729 | 20971 |

## Recommandations automatiques
- Aucune.

## Taille des Skills (estimation statique : caracteres / 4, PAS une mesure)
- git-fundamentals : ~4722 tokens
- git-conflicts : ~5259 tokens
- git-integration : ~4028 tokens
- git-analysis : ~4010 tokens
- git-recovery : ~3268 tokens
