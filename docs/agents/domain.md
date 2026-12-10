# Domain Docs

How the engineering skills should consume this repo's domain documentation when exploring the codebase.

## Before exploring, read these

- **`CONTEXT.md`** at the repo root — the domain glossary.
- **`docs/adr/`** — read ADRs that touch the area you're about to work in.

If any of these files don't exist, **proceed silently**. Don't flag their absence; don't suggest creating them upfront. The `/domain-modeling` skill (reached via `/grill-with-docs`) creates them lazily when terms or decisions actually get resolved.

## File structure

This is a single-context repo:

```
/
├── CONTEXT.md
├── docs/adr/
│   ├── 0001-….md
│   └── 0002-….md
└── Sources/
```

`CONTEXT.md` is the domain glossary. Do not duplicate it in `GLOSSARY.md`.

## Use the glossary's vocabulary

When your output names a domain concept (in an issue title, a refactor proposal, a hypothesis, a test name), use the term as defined in `CONTEXT.md`. Don't drift to synonyms the glossary explicitly avoids — `CONTEXT.md` records those under `_Avoid_` lines, and they are there because the drift already happened once.

If the concept you need isn't in the glossary yet, that's a signal — either you're inventing language the project doesn't use (reconsider) or there's a real gap (note it for `/domain-modeling`).

## Flag ADR conflicts

If your output contradicts an existing ADR, surface it explicitly rather than silently overriding:

> _Contradicts ADR-0003 (evidence chain for judgements) — but worth reopening because…_

The same applies to the locked principles in the historical wayfinder map (#1) — "Orchestrate, don't replace", the Tier 1/2/3 requirement layering, no automatic provisioning, and Rule of Two. ADR-0009 clarifies that selecting an already-installed project toolchain is non-mutating Resolve work; installing missing tools or trusting configuration remains provisioning. Contradicting those decisions is a reopening, not an oversight.
