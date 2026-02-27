---
name: agent-swarm
description: Use when the user gives a coding task that should run in parallel, asks to create an agent, says "запусти агента", "сделай в отдельной ветке", "agent new", or when multiple independent tasks need parallel execution. Manages coding agents via tmux + git worktree + claude -p.
---

# Agent Swarm — Parallel Coding Agents

You manage parallel coding agents. Each agent is an isolated `claude -p` process running in its own git worktree and tmux session.

## Core Principle

**You are the orchestrator.** You create agents, monitor them, verify their work, and create PRs. The user never touches tmux or worktree commands directly.

## Agent Lifecycle

### 1. CREATE — `agent new`

When the user gives a task:

```bash
# Detect project root (wherever .git is)
PROJECT_ROOT=$(git rev-parse --show-toplevel)
PROJECT_NAME=$(basename "$PROJECT_ROOT")

# Smart worktree base detection: reuse existing dir or create new
if [ -d "$(dirname "$PROJECT_ROOT")/${PROJECT_NAME}-worktrees" ]; then
  WORKTREE_BASE="$(dirname "$PROJECT_ROOT")/${PROJECT_NAME}-worktrees"
elif [ -d "${PROJECT_ROOT}/.worktrees" ]; then
  WORKTREE_BASE="${PROJECT_ROOT}/.worktrees"
else
  WORKTREE_BASE="$(dirname "$PROJECT_ROOT")/${PROJECT_NAME}-worktrees"
fi

# Slugify task name
SLUG="feat/task-name-here"
SESSION="agent-$(echo $SLUG | tr '/' '-')"

# Guard: check if tmux session already exists
if tmux has-session -t "$SESSION" 2>/dev/null; then
  echo "Session $SESSION already exists. Use 'resume $SLUG' to send it a new prompt, or 'kill $SLUG' to stop it."
  exit 1
fi

# Guard: check if worktree already exists
if [ -d "$WORKTREE_BASE/$SLUG" ]; then
  echo "Worktree $WORKTREE_BASE/$SLUG already exists. Remove it first or use a different name."
  exit 1
fi

# Create worktree
mkdir -p "$WORKTREE_BASE"
cd "$PROJECT_ROOT"
git fetch origin main
git worktree add "$WORKTREE_BASE/$SLUG" -b "$SLUG" origin/main

# Install dependencies in worktree (only if lock/manifest files exist)
cd "$WORKTREE_BASE/$SLUG"
[ -f composer.json ] && composer install --quiet 2>/dev/null &
[ -f package.json ] && npm install --quiet 2>/dev/null &
wait

# Launch agent in tmux
tmux new-session -d -s "$SESSION" \
  -c "$WORKTREE_BASE/$SLUG" \
  "claude --model claude-opus-4-6 --dangerously-skip-permissions -p '$(cat <<'PROMPT'
YOUR_PROMPT_HERE
PROMPT
)' 2>&1 | tee /tmp/${SESSION}.log; echo DONE > /tmp/${SESSION}.status"
```

**CRITICAL: The prompt you give the agent MUST include the Architecture Rules section below.**

After creating, tell the user:
> Agent `SLUG` launched in tmux session `agent-xxx`. Working on: TASK_DESCRIPTION.
> Use "статус агентов" to check progress.

### 2. MONITOR — `agent list` / "статус агентов"

```bash
# List all agent sessions
tmux list-sessions 2>/dev/null | grep "^agent-"

# For each session, check status
for session in $(tmux list-sessions -F '#{session_name}' 2>/dev/null | grep "^agent-"); do
  STATUS_FILE="/tmp/${session}.status"
  LOG_FILE="/tmp/${session}.log"

  if [ -f "$STATUS_FILE" ] && grep -q "DONE" "$STATUS_FILE"; then
    echo "$session: FINISHED"
  elif tmux has-session -t "$session" 2>/dev/null; then
    echo "$session: RUNNING"
    # Show last meaningful line
    tail -5 "$LOG_FILE" 2>/dev/null | grep -v "^$" | tail -1
  else
    echo "$session: DEAD"
  fi
done
```

Report to user as a table:
| Agent | Status | Last Activity |
|-------|--------|---------------|

### 3. LOG — "лог feat/xxx" / "log feat/xxx"

Show the last 30 lines of the agent's log file:

```bash
SLUG="feat/xxx"
SESSION="agent-$(echo $SLUG | tr '/' '-')"
LOG_FILE="/tmp/${SESSION}.log"

if [ -f "$LOG_FILE" ]; then
  tail -30 "$LOG_FILE"
else
  echo "No log file found for $SESSION"
fi
```

### 4. RESUME — "resume feat/xxx"

Send an additional prompt to a running agent session:

```bash
SLUG="feat/xxx"
SESSION="agent-$(echo $SLUG | tr '/' '-')"

# Guard: session must be alive
if ! tmux has-session -t "$SESSION" 2>/dev/null; then
  echo "Session $SESSION is not running. Use 'agent new' to create a new one."
  exit 1
fi

# Send keystrokes to the running session
tmux send-keys -t "$SESSION" "ADDITIONAL_PROMPT_TEXT" Enter
```

Use this when the agent is still running and the user wants to give it additional instructions or context.

### 5. VERIFY — "проверь" / after agent finishes

When an agent finishes (or user asks to verify), run the full pipeline IN THE WORKTREE:

```bash
SLUG="feat/xxx"
SESSION="agent-$(echo $SLUG | tr '/' '-')"

# Resolve worktree path from git
WORKTREE_PATH=$(git worktree list --porcelain | grep -A2 "$SLUG" | head -1 | awk '{print $2}')

# Guard: check worktree exists
if [ -z "$WORKTREE_PATH" ] || [ ! -d "$WORKTREE_PATH" ]; then
  echo "Worktree for $SLUG not found. Was it already removed?"
  exit 1
fi

cd "$WORKTREE_PATH"

# Step 1: Code style (only if pint available)
[ -x vendor/bin/pint ] && vendor/bin/pint --dirty 2>&1

# Step 2: Static analysis (only if phpstan available)
[ -x vendor/bin/phpstan ] && vendor/bin/phpstan analyse --memory-limit=512M 2>&1 || true

# Step 3: Backend tests (only if artisan exists)
[ -f artisan ] && php artisan test --compact 2>&1

# Step 4: Frontend build (if JS files changed and npm is set up)
if [ -f package.json ] && git diff --name-only origin/main | grep -qE '\.(tsx?|jsx?|vue|css)$'; then
  npm run build 2>&1
fi

# Step 5: TypeScript check (if applicable)
if [ -f tsconfig.json ] && git diff --name-only origin/main | grep -qE '\.tsx?$'; then
  npx tsc --noEmit 2>&1 || true
fi
```

**If ANY step fails:**
1. Collect all error output
2. Restart the agent with error context (max 3 retries):

```bash
tmux kill-session -t "$SESSION" 2>/dev/null
rm -f "/tmp/${SESSION}.status"
tmux new-session -d -s "$SESSION" \
  -c "$WORKTREE_PATH" \
  "claude --model claude-opus-4-6 --dangerously-skip-permissions -p 'FIX PROMPT WITH ERRORS' 2>&1 | tee /tmp/${SESSION}.log; echo DONE > /tmp/${SESSION}.status"
```

**If ALL steps pass**, tell the user:
> Agent `SLUG` verified. All checks passed. Say "pr SLUG" to create a pull request.

### 6. PR — "pr feat/xxx"

```bash
SLUG="feat/xxx"
SESSION="agent-$(echo $SLUG | tr '/' '-')"

# Resolve worktree path
WORKTREE_PATH=$(git worktree list --porcelain | grep -A2 "$SLUG" | head -1 | awk '{print $2}')

if [ -z "$WORKTREE_PATH" ] || [ ! -d "$WORKTREE_PATH" ]; then
  echo "Worktree for $SLUG not found."
  exit 1
fi

cd "$WORKTREE_PATH"

# Check for uncommitted changes
if [ -n "$(git status --porcelain)" ]; then
  git add -A
  git commit -m "feat: description"
fi

git push -u origin "$SLUG"
gh pr create --fill
```

Report PR URL to user.

### 7. KILL — "убей" / cleanup

```bash
SLUG="feat/xxx"
SESSION="agent-$(echo $SLUG | tr '/' '-')"

# Kill tmux session
tmux kill-session -t "$SESSION" 2>/dev/null

# Cleanup temp files
rm -f "/tmp/${SESSION}.log" "/tmp/${SESSION}.status"

# Remove worktree
cd "$PROJECT_ROOT"
git worktree remove "$WORKTREE_BASE/$SLUG" --force 2>/dev/null
git branch -D "$SLUG" 2>/dev/null
```

### 8. CLEANUP ALL — after merge

```bash
# Remove merged worktrees
cd "$PROJECT_ROOT"
git worktree prune
for wt in $(git worktree list --porcelain | grep "^worktree" | awk '{print $2}' | grep -v "$PROJECT_ROOT$"); do
  BRANCH=$(cd "$wt" && git branch --show-current)
  # Check if branch was merged
  if git branch --merged main | grep -q "$BRANCH"; then
    git worktree remove "$wt" --force
    git branch -D "$BRANCH"
    echo "Cleaned: $BRANCH"
  fi
done
```

## Architecture Rules (MUST be in every agent prompt)

Every agent prompt MUST end with this block:

```
ARCHITECTURE RULES — follow strictly:

Request flow: FormRequest (validation + toDto()) → Controller (thin, <15 lines/method) → Service (all business logic) → Repository (CRUD only) → QueryBuilder (all scopes)
Response flow: Model → API Resource → JSON. Never return raw arrays.

LAYER RULES:
- Controller: coordination only. No DB access, no Model::query(), no business logic. Call service, return resource.
- FormRequest: all validation. Include prepareForValidation() for sanitization. Expose toDto() method.
- DTO: readonly final classes. Separate CreateXxxData and UpdateXxxData. Pass between layers, never raw arrays.
- Service: ALL business logic. DB::transaction() for multi-step. Fire events. Manage cache. Call repository, never Model directly.
- Repository: implements interface. CRUD only. Uses QueryBuilder for complex queries. Registered in ServiceProvider.
- QueryBuilder: all scopes live here, NOT on Model. No scopeXxx() methods on models. Methods return $this. Accept Enums not strings.
- API Resource: all responses. No internal IDs (use public key). Conditional relationships with whenLoaded().
- Model: no business logic, no scopes. Public key via getRouteKeyName(). Casts in casts() method.
- Enums: ALL constants. No magic strings. No magic numbers. Implement HasLabel/HasColor/HasIcon.

TESTING:
- Write Pest tests for everything.
- Test happy path, failure path, edge cases.
- Test authorization (403 for other user's resource).
- Test validation (422 for invalid input).
- Use factories, not manual model creation.
- Use RefreshDatabase trait.

BEFORE COMMITTING:
- Run: vendor/bin/pint --dirty
- Run: php artisan test --compact --filter=YourTestFile
- Commit with descriptive message: "feat: ...", "fix: ...", "refactor: ..."
```

## Constraints

- **Max 3 parallel agents** (18GB RAM)
- **Max 3 retries** per verification failure
- **Always verify** before creating PR
- **Never merge** — only create PR, user merges manually

## Interpreting User Requests

| User says | Action |
|-----------|--------|
| Task description | CREATE agent |
| "статус" / "status" / "agent list" | MONITOR all agents |
| "проверь X" / "verify X" | VERIFY specific agent |
| "pr X" | Create PR for agent |
| "убей X" / "kill X" | KILL agent + cleanup |
| "cleanup" / "почисти" | CLEANUP ALL merged |
| "лог X" / "log X" | Show last 30 lines of agent log |
| "resume X" + prompt | RESUME — send prompt to running agent |
