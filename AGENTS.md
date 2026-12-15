# AGENTS.md

This repo is a collection of OpenCode agents and skills, not a runnable software project. There are no build, test, lint, or typecheck commands — no `package.json`, `requirements.txt`, CI, or Makefile.

## Structure

- `agents/` — OpenCode subagent `.md` files (each delegates to a skill).
- `skills/` — skill `SKILL.md` files with concrete conventions and workflows.

## Agents & Skills

- `agents/code-commentator/code-commentator.md` — subagent for commenting Python code. It delegates to `skills/add-python-comments/SKILL.md`.
- `skills/add-python-comments/SKILL.md` — the authoritative source for Python commenting conventions.

## Conventions

- Inline/block comments: PEP 8.
- Docstrings: PEP 257 (numpydoc / Google style for multi-line).
- Comments explain the **why**, not the **what**. Do not comment self-evident code.
- Before finishing, run `python -m py_compile` on any Python file you touched to confirm it still parses.

## How to Work

When asked to comment Python code, load/use the `add-python-comments` skill first, then apply its conventions. Do not invent a different commenting style.
