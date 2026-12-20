# Architecture de git-agent

```
git-agent/
├── .claude/
│   ├── agents/git-agent.md            agent principal : routage, modes, sécurité, format des comptes rendus
│   ├── skills/                         SKILL.md = cas courants ; fichier complémentaire = cas avancés, lu à la demande
│   │   ├── git-fundamentals/           SKILL.md (modèle de Git) + reference-avancee.md (dépôts particuliers, config, inspection approfondie, shells)
│   │   ├── git-conflicts/              SKILL.md (méthode, conflits courants) + cas-specifiques.md (binaires, lockfiles, migrations, sémantiques…)
│   │   ├── git-integration/            SKILL.md (merge, rebase, cherry-pick, revert, push) + operations-avancees.md (rebase -i, backport, réécriture, PR)
│   │   ├── git-analysis/               SKILL.md (commits, branches, origine, PR) + bisect-et-revue.md (bisect, revue d'historique)
│   │   └── git-recovery/               SKILL.md (récupérations courantes) + procedures-rares.md
│   ├── hooks/git-agent-guard.ps1       garde PreToolUse (Bash, PowerShell, Edit, Write)
│   └── settings.json                   permissions + enregistrement du hook
├── docs/ARCHITECTURE.md, SECURITY.md
├── tests/
│   ├── run-routing-tests.ps1          routage réel des Skills (Claude Code), budget plafonné
│   ├── skill-routing/scenarios.json   42 scénarios + README (grille de correction)
│   ├── skill-routing/baseline/        rapports de référence anonymisés (versionnés)
│   ├── skill-routing/results/         rapports générés (ignorés par .gitignore)
│   ├── test-hook.ps1                  tests de sécurité du hook
│   └── README.md
├── .gitignore
└── README.md
```

## 1. Agent principal

`git-agent.md` est chargé en entier à chaque session (corps ≈ 8 Ko). Il ne contient que ce qui sert à **toutes** les demandes :
- §1 Routage : quel Skill charger, quand en charger un second, cas limites ;
- §2 Modes Analyse / Préparation / Exécution ;
- §3 Inspection **ciblée** : aucune commande pour une question théorique, `git status` seulement si l'état du dépôt est en jeu, `git log` / `git stash list` seulement si la demande porte sur l'historique / les stash ; `git status` obligatoire avant toute opération qui modifie le dépôt ;
- §4–5 Sécurité et confidentialité (règles courtes ; le détail vit dans les Skills et dans ce dossier `docs/`) ;
- §6 Vérification et format de compte rendu **proportionné** : réponse directe pour un problème simple, diagnostic + solution + précautions pour un problème intermédiaire, format structuré en cinq sections pour un problème complexe.

Les procédures et les connaissances techniques sont dans les Skills, pas dans l'agent.

## 2. Les cinq Skills

| Skill | Responsabilité | N'est pas responsable de |
|---|---|---|
| `git-fundamentals` | expliquer Git (concepts, commandes, messages) ; inspecter un dépôt inhabituel | conflits, opérations, analyse de commits précis, pertes |
| `git-conflicts` | conflit présent ou à relire, y compris conflits sémantiques ; terminer l'opération en cours | prévoir des conflits (integration), défaire une fusion terminée (recovery) |
| `git-integration` | préparer/exécuter merge, rebase, cherry-pick, revert (même d'un commit poussé), backport, push | résoudre un conflit présent, analyser en profondeur, récupérer une perte |
| `git-analysis` | comprendre les changements : commits, branches, historique, blame, bisect, revue, rapport de PR | exécuter des opérations, conflits, récupération |
| `git-recovery` | données perdues ou opération ratée à défaire | annulation volontaire d'un commit sain (integration) |

Les frontières les plus délicates sont tranchées par des règles explicites, présentes à la fois dans la description du Skill (phrase « Ne pas charger pour… ») et dans l'agent (§1, cas limites) :
- conflit pendant un rebase ou un cherry-pick → `git-conflicts` seul ;
- « annuler un commit » volontaire → integration ; incident → recovery ;
- explication théorique → fundamentals ; opération à préparer → integration.

## 3. Routage et chargement progressif

Fonctionnement de Claude Code :
1. Les **descriptions** des Skills (frontmatter) sont présentes dans le contexte en permanence. Elles servent à décider. Chacune reste sous 1 024 caractères et contient déclencheurs **et** exclusions.
2. Le **contenu** d'un `SKILL.md` n'est injecté que lorsque l'outil `Skill` est appelé. Chaque `SKILL.md` ne contient que les procédures courantes, soit 3 000 à 3 800 tokens environ (estimation statique caractères / 4, pas une mesure ; avant le découpage, 3 300 à 5 300).
3. Les sections avancées ou rares sont dans **un** fichier complémentaire par Skill, que le `SKILL.md` annonce (« le lire avec l'outil Read seulement si… ») et renvoie section par section, en gardant la même numérotation : les références croisées (« `git-integration` §8.2 ») restent valides. Ces fichiers ne sont lus que si le cas se présente ; le banc de routage enregistre ceux qui sont lus (colonne « Ref. lues »).
4. L'agent ne précharge aucun Skill : le champ `skills:` du frontmatter de l'agent n'est volontairement **pas** utilisé, car il injecterait les cinq contenus à chaque démarrage.

Règles d'économie appliquées :
- **Aucun Skill** pour une réponse courte et certaine ou une demande hors Git.
- **Un seul Skill** par défaut. Chaque Skill est autonome pour son domaine : il ne renvoie plus à `git-fundamentals` pour l'inspection.
- **Un second Skill seulement à l'étape qui l'exige** (analyse → puis intégration ; conflit apparu pendant une intégration), jamais « par précaution ».
- Les références croisées entre Skills sont des renvois (« voir `git-recovery` »), pas des copies de contenu.

La qualité du routage se mesure avec `tests/run-routing-tests.ps1` (Skills réellement invoqués, fichiers complémentaires lus, tokens, coût, durée) : voir `tests/README.md`.

**Influence de l'environnement (mesurée le 2026-12-20, Claude Code 2.1.353, 4 scénarios).** Dans l'environnement habituel de la machine de développement, 58 Skills sont proposés au modèle (plugins et Skills de l'utilisateur, serveurs MCP) ; en environnement isolé (`--setting-sources project,local --strict-mcp-config`), 23 (les 5 Skills Git et 18 Skills intégrés à Claude Code, impossibles à retirer). Le routage a été identique ; le contexte de base d'une question sans Skill est passé de 24 791 à 16 696 tokens d'entrée et le coût moyen de 0,185 à 0,112 USD. Ce coût dépend donc surtout de ce qui est installé à côté de l'agent, pas de l'agent lui-même.

## 4. Hook et permissions

Le hook est déclaré dans `settings.json` (PreToolUse, matcher `Bash|PowerShell|Edit|Write`, forme exécutable `powershell.exe -File …`, `timeout` 30 s, `onFailure: block`). Il lit le JSON de l'événement sur stdin :
- pas de sortie et exit 0 → flux de permissions normal (règles `allow`/`deny`, dialogue) ;
- JSON `permissionDecision: ask|deny` → dialogue forcé ou refus, avec une raison lisible ;
- exit 2 → blocage (entrée illisible, erreur interne).

Interaction : règle `deny` de settings → toujours refusé ; hook `deny` → refusé ; hook `ask` → dialogue (sa priorité face à une règle `allow` n'est pas documentée, d'où l'usage de `deny` pour les cas critiques) ; ni l'un ni l'autre → règles `allow` sinon dialogue. Détails et limites : `docs/SECURITY.md`.

Quand l'agent est lancé comme **sous-agent**, il ne peut pas dialoguer : il ne fait que ce qui est explicitement autorisé dans la demande. Les dialogues de permission et le hook restent actifs. Pour une session d'exécution interactive, préférer `claude --agent git-agent`.

## 5. Choix de conception

- **Cinq Skills, pas plus** : découpage par intention utilisateur, et non par commande, pour qu'une demande corresponde à un seul Skill.
- **Agent léger** : tout ce qui n'est pas utile à chaque demande est dans un Skill ; dans un Skill, ce qui n'est pas utile au cas courant est dans son fichier complémentaire (un seul par Skill, pour ne pas fragmenter).
- **Hook en PowerShell 5.1** : présent sur tout Windows 11 sans installation. Fichier en ASCII pur, car PowerShell 5.1 lit les fichiers sans BOM dans la page de code ANSI.
- **Fail closed** : en cas de doute, d'entrée illisible ou d'erreur, l'appel est bloqué.
- **Tests réduits à l'essentiel** : routage réel et sécurité du hook. Le comportement de Git lui-même n'est pas re-testé.
