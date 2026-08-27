# Agent Swarm — Claude Code Skill

> Открытый проект [EQ Platform](https://eq.team) — [страница проекта](https://eq.team/open-source/oss-agent-swarm-skill/)

Parallel coding agents via `tmux` + `git worktree` + `claude -p`.

Launch multiple isolated Claude agents that work on separate features simultaneously, each in its own git worktree and tmux session. You orchestrate — they code.

## Requirements

- [tmux](https://github.com/tmux/tmux) — terminal multiplexer
- [git](https://git-scm.com/) — version control (worktree support)
- [claude](https://docs.anthropic.com/en/docs/claude-code) — Claude Code CLI (`claude-code`)
- [gh](https://cli.github.com/) — GitHub CLI (for PR creation)

## Installation

### Method 1: Clone and install

```bash
git clone https://github.com/k-mazurov/agent-swarm-skill.git
cd agent-swarm-skill
./install.sh
```

### Method 2: Manual copy

```bash
mkdir -p ~/.claude/skills/agent-swarm
cp SKILL.md ~/.claude/skills/agent-swarm/SKILL.md
```

Then restart Claude Code to pick up the new skill.

## Usage

The skill activates automatically when you give Claude Code a coding task that should run in parallel. You can also trigger it explicitly:

| Command | What it does |
|---------|-------------|
| _"Add user avatars feature"_ | Creates an agent on a new branch |
| `agent new` | Explicitly create a new agent |
| `status` / `статус` | Show all running agents |
| `log feat/xxx` / `лог feat/xxx` | Show last 30 lines of agent output |
| `resume feat/xxx` + instructions | Send additional prompt to running agent |
| `verify feat/xxx` / `проверь feat/xxx` | Run tests and checks on agent's work |
| `pr feat/xxx` | Create a pull request for the agent's branch |
| `kill feat/xxx` / `убей feat/xxx` | Stop agent and clean up worktree |
| `cleanup` / `почисти` | Remove all merged worktrees |

### Example session

```
You: Add a password reset feature and also update the user profile page

Claude: I'll launch two agents in parallel.
> Agent feat/password-reset launched. Working on: password reset flow.
> Agent feat/user-profile launched. Working on: user profile page updates.

You: статус

Claude:
| Agent              | Status  | Last Activity          |
|--------------------|---------|------------------------|
| feat/password-reset | RUNNING | Creating ResetService  |
| feat/user-profile   | RUNNING | Updating ProfileTest   |

You: log feat/password-reset

Claude: [shows last 30 lines of agent output]

You: проверь feat/password-reset

Claude: All checks passed. Say "pr feat/password-reset" to create a pull request.

You: pr feat/password-reset

Claude: PR created: https://github.com/you/project/pull/42
```

## How It Works

1. **Worktree isolation** — each agent gets its own git worktree branched from `origin/main`, so agents never conflict with each other or your working directory
2. **tmux sessions** — agents run as `claude -p` processes inside named tmux sessions, with output logged to `/tmp/agent-*.log`
3. **Dependency install** — automatically runs `composer install` or `npm install` if the relevant manifest file exists in the worktree
4. **Verification pipeline** — before creating a PR, runs code style (pint), static analysis (phpstan), tests (pest), frontend build, and TypeScript checks — only for tools that exist in the project
5. **Auto-retry** — if verification fails, the agent is restarted with error context (up to 3 retries)
6. **PR creation** — pushes the branch and creates a GitHub PR via `gh`

## Architecture Rules

Every agent prompt includes these rules to ensure consistent code structure:

- **Request flow**: FormRequest → Controller → Service → Repository → QueryBuilder
- **Response flow**: Model → API Resource → JSON
- **Controllers**: coordination only, no DB access, no business logic
- **Services**: all business logic, transactions, events, cache
- **Repositories**: CRUD only, implement interfaces
- **QueryBuilders**: all scopes (not on Model)
- **DTOs**: readonly final classes between layers
- **Testing**: Pest tests for happy path, failure path, edge cases, auth, validation

See [SKILL.md](SKILL.md) for the complete rules block.

## Configuration

- **Max parallel agents**: 3 (tuned for 18GB RAM)
- **Max retries per agent**: 3
- **Worktree location**: auto-detected — checks for existing `{project}-worktrees/` directory adjacent to the project, or creates one
- **Logs**: `/tmp/agent-{session}.log`
- **Status files**: `/tmp/agent-{session}.status`

## License

[MIT](LICENSE)
