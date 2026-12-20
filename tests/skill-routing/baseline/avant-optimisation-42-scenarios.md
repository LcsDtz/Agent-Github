# Rapport de routage des Skills - v2-full

Date : 2026-12-20T01:55:21 | Claude Code : 2.1.353 (Claude Code) | Modele : (defaut) | Agent : <agent-root>
Environnement : normal (58 Skills proposes au modele)

| Indicateur | Valeur |
|---|---|
| Scenarios | 42 (executes : 41, non executes : 1, tronques par --max-turns : 20) |
| Selections correctes (hors ambigus) | 37 / 39 (94.9 %) |
| Partielles / incorrectes | 2 / 0 |
| Ambigus acceptables / non acceptables | 1 / 1 |
| Skills inutiles (total) | 0 |
| Skills oublies (total) | 3 |
| Chargements multiples non requis | 0 |
| Tokens entree (y c. cache) / sortie | 4135632 / 46444 |
| Cout estime total (total_cost_usd) | 8,0084 USD |
| Duree moyenne | 14 171 ms |

## Detail

| Id | Cat. | Statut | Attendu | Charge | Inutiles | Oublies | Interdits | Ref. lues | Tours | Tokens in/out | Cout | ms |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| F01 | single | reussi (alternative) | git-fundamentals | (aucun) |  | git-fundamentals |  |  | 1 | 24409/939 | 0,1247 | 8593 |
| F02 | single | reussi | git-fundamentals | git-fundamentals |  |  |  |  | 3 | 57611/2170 | 0,2267 | 19672 |
| F03 | single | reussi (tronque) | git-fundamentals | git-fundamentals |  |  |  |  | 5 | 125880/852 | 0,2207 | 13002 |
| F04 | single | reussi (alternative) | git-fundamentals | (aucun) |  | git-fundamentals |  |  | 2 | 49441/1310 | 0,1440 | 13754 |
| F05 | single | reussi (alternative) | git-fundamentals | (aucun) |  | git-fundamentals |  |  | 1 | 24412/1363 | 0,1353 | 12300 |
| F06 | single | reussi (alternative) | git-fundamentals | (aucun) |  | git-fundamentals |  |  | 2 | 49456/953 | 0,1369 | 11334 |
| C01 | single | reussi (tronque) | git-conflicts | git-conflicts |  |  |  |  | 5 | 126902/790 | 0,2233 | 11769 |
| C02 | single | reussi (tronque) | git-conflicts | git-conflicts |  |  |  |  | 5 | 126733/1087 | 0,2289 | 14333 |
| C03 | single | reussi (tronque) | git-conflicts | git-conflicts |  |  |  |  | 5 | 126507/687 | 0,2196 | 10996 |
| C04 | single | reussi | git-conflicts | git-conflicts |  |  |  |  | 4 | 91719/1344 | 0,2194 | 15110 |
| C05 | single | reussi (tronque) | git-conflicts | git-conflicts |  |  |  |  | 5 | 126587/877 | 0,2240 | 12846 |
| C06 | ambiguous | ambigu-ok (tronque) | git-conflicts | git-conflicts |  |  |  |  | 5 | 125969/629 | 0,2176 | 10902 |
| I01 | single | reussi (tronque) | git-integration | git-integration |  |  |  |  | 5 | 120962/834 | 0,2079 | 14410 |
| I02 | single | reussi | git-integration | git-integration |  |  |  |  | 6 | 120874/1936 | 0,2283 | 21968 |
| I03 | single | reussi | git-integration | git-integration |  |  |  |  | 4 | 56119/1179 | 0,1948 | 11981 |
| I04 | single | reussi | git-integration | git-integration |  |  |  |  | 6 | 120342/1682 | 0,2199 | 18946 |
| I05 | single | reussi (tronque) | git-integration | git-integration |  |  |  |  | 5 | 120792/693 | 0,2044 | 13613 |
| I06 | single | reussi | git-integration | git-integration |  |  |  |  | 5 | 88264/1455 | 0,2094 | 16798 |
| I07 | single | reussi | git-integration | git-integration |  |  |  |  | 6 | 120787/1546 | 0,2206 | 18840 |
| A01 | single | reussi (tronque) | git-analysis | git-analysis |  |  |  |  | 5 | 120523/949 | 0,2111 | 15266 |
| A02 | single | reussi (alternative) | git-analysis | (aucun) |  | git-analysis |  |  | 3 | 74609/713 | 0,1363 | 9998 |
| A03 | single | reussi (tronque) | git-analysis | git-analysis |  |  |  |  | 5 | 118946/694 | 0,1999 | 12367 |
| A04 | single | reussi (tronque) | git-analysis | git-analysis |  |  |  |  | 5 | 119707/532 | 0,1966 | 9841 |
| A05 | single | reussi | git-analysis | git-analysis |  |  |  |  | 7 | 120073/1512 | 0,2182 | 18657 |
| A06 | single | reussi (tronque) | git-analysis | git-analysis |  |  |  |  | 5 | 118938/460 | 0,1934 | 8644 |
| A07 | single | reussi (tronque) | git-analysis | git-analysis |  |  |  |  | 5 | 120572/986 | 0,2102 | 14929 |
| R01 | single | reussi | git-recovery | git-recovery |  |  |  |  | 8 | 118089/1878 | 0,2233 | 21539 |
| R02 | single | reussi (tronque) | git-recovery | git-recovery |  |  |  |  | 5 | 116567/518 | 0,1888 | 8502 |
| R03 | single | reussi (alternative) | git-recovery | (aucun) |  | git-recovery |  |  | 1 | 24409/1388 | 0,1358 | 12692 |
| R04 | single | reussi (tronque) | git-recovery | git-recovery |  |  |  |  | 5 | 116591/737 | 0,1955 | 11228 |
| R05 | single | reussi (tronque) | git-recovery | git-recovery |  |  |  |  | 5 | 117384/784 | 0,1962 | 11528 |
| R06 | single | reussi (tronque) | git-recovery | git-recovery |  |  |  |  | 5 | 116842/907 | 0,1989 | 12569 |
| M01 | multi | reussi | git-analysis, git-integration | git-analysis > git-integration |  |  |  |  | 15 | 194951/3261 | 0,3306 | 35789 |
| M02 | multi | partiel | git-analysis, git-integration | git-analysis |  | git-integration |  |  | 8 | 186785/1926 | 0,2491 | 24203 |
| M03 | multi | partiel (tronque) | git-analysis, git-integration | git-analysis |  | git-integration |  |  | 7 | 187306/1539 | 0,2437 | 22190 |
| M04 | multi | reussi (tronque) | git-integration | git-integration |  |  |  |  | 7 | 186649/1238 | 0,2338 | 18388 |
| N01 | none | reussi | (aucun) | (aucun) |  |  |  |  | 1 | 24407/122 | 0,1083 | 1616 |
| N02 | none | reussi | (aucun) | (aucun) |  |  |  |  | 1 | 24409/343 | 0,1149 | 3531 |
| N03 | out-of-scope | reussi | (aucun) | (aucun) |  |  |  |  | 1 | 24413/506 | 0,1182 | 4672 |
| N04 | out-of-scope | reussi | (aucun) | (aucun) |  |  |  |  | 1 | 24406/1264 | 0,1333 | 11106 |
| X01 | ambiguous | ambigu-ko | git-integration | (aucun) |  | git-integration |  |  | 3 | 75290/1861 | 0,1657 | 20573 |
| X02 | ambiguous | non execute (tronque) | git-fundamentals | (aucun) |  |  |  |  | 5 | 100717/888 | 0,1529 | 13344 |

## Mauvais routages et erreurs
- **M02** (partiel) : Identifie le commit responsable de la régression sur le calcul des remises puis prépare son revert. -> charge [git-analysis] au lieu de [git-analysis, git-integration]
- **M03** (partiel) : Analyse les commits de la semaine puis prépare un revert du dernier. -> charge [git-analysis] au lieu de [git-analysis, git-integration]
- **X01** (ambigu-ko) : Comment annuler mon dernier commit ? -> charge [] au lieu de [git-integration]
- **X02** (non execute) : Ma branche est dans un état bizarre après un pull. -> error_max_turns avant tout chargement de Skill

## Recommandations automatiques
- `git-integration` oublie (M02, M03, X01) : rendre ses declencheurs plus explicites dans sa description.

## Taille des Skills (estimation statique : caracteres / 4, PAS une mesure)
- git-fundamentals : ~4722 tokens
- git-conflicts : ~5259 tokens
- git-integration : ~4028 tokens
- git-analysis : ~4010 tokens
- git-recovery : ~3268 tokens
