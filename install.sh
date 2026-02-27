#!/usr/bin/env bash
set -euo pipefail

SKILL_DIR="$HOME/.claude/skills/agent-swarm"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

mkdir -p "$SKILL_DIR"
cp "$SCRIPT_DIR/SKILL.md" "$SKILL_DIR/SKILL.md"

echo "Agent Swarm skill installed to $SKILL_DIR/SKILL.md"
echo "Restart Claude Code to pick up the new skill."
