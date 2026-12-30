# skills-only.sed — turns the kit's Claude Code wording into tool-neutral text
# for `install.sh --skills-only` (sed -E; must run on BSD and GNU sed).
#
# Order matters: whole-line rewrites first, then paths, then leftover names.
# scripts/test-skills-only.sh fails on any Claude-only path that slips through,
# so a new one in a skill shows up there and gets a rule here.

# --- Lines that only make sense with Claude Code's hooks or a full install ---
/^user-invocable:/d
/^- `loop-detect\.sh` is the syntactic counterpart/d
/^- `agent_docs\/\*\.md` \(kit-only\)/d
/^- You're migrating from a `\.claude\/`-only setup/d
/^- Fresh kit installs where you haven't decided yet/d
/^- Built on the agent-handoff \(CLA-37\)/d
/^5\. `\.claude\/settings\.json` — active hooks and permissions$/d

# --- Whole sentences ---------------------------------------------------------
s/^4\. \*\*Run full verification suite\*\* in order\..*$/4. **Run full verification suite** in order. If the project declares its commands (`AGENTS.md`, package scripts, a Makefile), use those verbatim; otherwise fall back to the usual ones for the stack. If the project has no such check, report that step as *not applicable* — never as passed:/
s/ — cite the verification ledger via `\/verification-status`: the auto-gate runs, the smoke-test result,/ — the checks you ran and their results, the smoke-test result,/
s/; for raw session numbers use \/scorecard\././
s/^- Mutation testing belongs in this on-demand audit, not in `quality-gate\.sh`.*$/- Mutation testing belongs in this on-demand audit, not in a check that runs on every edit: a mutation run re-executes the suite once per mutant/
s/`quality-gate\.sh` fires after every edit; run the full suite here too\./Run the full suite, not only the tests for the files you touched./
s/ \(see `agent_docs\/subagents\.md → Runtime Handoff`\)\. Sub-agent invocations are logged to telemetry automatically \(`agent-invocations\.jsonl`\)\././
s/^Spawn the `planner` sub-agent with the spec\./Plan from the spec by following `.claude\/agents\/planner.md`, in a sub-agent if your tool has them./
s/ is an optional `\.claude\/extensions\/` adapter, deliberately out of core/ is out of scope here/
s/ \(those go in `tasks\/lessons\/<YYYY-MM-DD>-<slug>\.md` using `tasks\/lessons\/_TEMPLATE\.md`\)/ (those go in `tasks\/lessons\/<YYYY-MM-DD>-<slug>.md`: what went wrong, why, and the rule)/
s/ — see agent_docs\/skills\.md$//
s/^After generating, run the skill validator:$/After generating, check that every skill has a `name` that matches its folder and a one-line `description`:/
s/^"\$\{CLAUDE_SKILL_DIR\}\/\.\.\/\.\.\/\.\.\/scripts\/validate-skills\.sh"$/head -4 .agents\/skills\/*\/SKILL.md/
s/Ran the skill validator with no failures/Every `name` matches its folder and every `description` is one line/
s/verbose conventions belong in `agent_docs\/conventions\.md` or/verbose conventions belong in the project's contributor docs or/
s/^4\. Read any framework-specific docs in `agent_docs\/project\/`/4. Read any framework-specific docs in `docs\/`/
s/crossed off\. See$/crossed off./
/^`agent_docs\/testing\.md → Test-First`\.$/d
s/Read `tasks\/lessons\/_index\.md` for accumulated corrections/Read `tasks\/lessons\/_index.md`, if it exists, for accumulated corrections/
s/^([0-9]\.) Read `CODEBASE_MAP\.md` for project understanding$/\1 Read `CODEBASE_MAP.md` if it exists, otherwise the README, for project understanding/
s/^([0-9]\.) Read `CODEBASE_MAP\.md` to identify/\1 Read `CODEBASE_MAP.md` if it exists, otherwise the README, to identify/

# --- Sub-agents: each tool dispatches them its own way ------------------------
/^ *subagent_type: "general-purpose",$/d
s/^( *)Task\($/\1sub-agent(/
s/dispatch one Task in a \*\*single message containing all tool calls\*\* so they run concurrently\. Pattern per Task:/start one sub-agent, all at the same time so they run concurrently. If your tool has no sub-agents, run the audits one after another yourself. Pattern per sub-agent:/
s/Dispatch one Task per finding in a single message \(parallel\)/Start one sub-agent per finding, in parallel/
s/Wait for all Tasks to complete/Wait for all sub-agents to complete/
s/there is no `\.claude\/skills\/security-reviewer\/SKILL\.md`/it has no `SKILL.md`/
s/any single Task errors out/any single sub-agent errors out/
s/in a fresh Task with/in a fresh sub-agent with/
s/Use the `Agent` tool with `subagent_type=Explore` for organic exploration/Explore organically, in a sub-agent if your tool has them/
s/^Use the `Agent` tool\. \*\*One message, multiple tool calls\*\* — they must run concurrently\./Start the sub-agents at the same time so they run concurrently. If your tool has no sub-agents, write each design yourself, one after another, without looking back at the earlier ones./
s/are spawned in \*\*one message\*\* with multiple `Agent` tool calls/are started at the same time/

# --- Claude Code commands and tools --------------------------------------------
s/\(`\/loop`, cron,/(cron,/
s/\(e\.g\., `\/loop weekly` or a Friday cron\)/(e.g., a Friday cron)/
s/\/loop (daily |weekly |monthly )? *\//\//g
/^\/schedule /d
s/^## Loop \/ Schedule Integration$/## Running it on a schedule/
s/\(e\.g\., `\$ARGUMENTS`\)/(the text the user passed with it)/
s/Automations and hook invocations/Automations/
s/the WebFetch budget/the fetch budget/
s/Confirm before WebFetch/Confirm before fetching/
s/`WebFetch`|\*\*WebFetch\*\*|WebFetch/your web fetch tool/g
s/User corrects Claude \| Claude discovers/User corrects the agent | The agent discovers/
s/the whole CLAUDE\.md lifecycle/the whole lifecycle/
s/ \(per CLAUDE\.md "if something goes sideways"\)//
s/Editing CLAUDE\.md is a kit-managed change;/That file belongs to the project;/
s/correcting Claude/correcting the agent/
s/that Claude Code can automatically load/that your agent can load automatically/

s/(`\/open-pr` and|in) the code-reviewer/\1 the code review/
s/`\/open-pr` and the code review flag/`\/open-pr` and code review flag/
s/For removal, use the `dead-code-remover` agent which handles safe deletion with verification/For removal, delete one verified item at a time and run the tests after each/

# --- Names two Claude kits use (SO_RENAMED in skills-only.sh) --------------------
s/\/retro([^a-z\/-]|$)/\/code-retro\1/g

# --- Paths ---------------------------------------------------------------------
s/`\.claude\/hooks\/bar\.sh`/`scripts\/bar.sh`/
s/`tasks\/`, `agent_docs\/`, or `\.claude\/`/`tasks\/` or `.agents\/`/
s/\.hook-state\/agent-handoff\.md/tasks\/feature-cycle-handoff.md/g
s/\.claude\/skills\/_shared\/blocks\//.agents\/kits\/code-kit\/blocks\//g
s/\.claude\/skills\//.agents\/skills\//g
s/\.claude\/agents\//.agents\/kits\/code-kit\/agents\//g
s/\.claude\/(golden-principles|principles-library|known-sources)/.agents\/\1/g
s/`\.claude\/`/`.agents\/`/g
s/agent_docs\/project\//docs\//g
s/\.\.\/\.\.\/\.\.\/\.\.\/agent_docs\//..\/..\/..\/kits\/code-kit\/@docs@\//g
s/agent_docs\//.agents\/kits\/code-kit\/@docs@\//g
s/@docs@/agent_docs/g

# --- Rules file ------------------------------------------------------------------
s/`CLAUDE\.project\.md`, `AGENTS\.md`/`AGENTS.md`/
s/The kit.s hooks and approval rules apply either way: a playbook never loosens them\./Approval rules apply either way: a playbook never loosens them./
s/CLAUDE\.project\.md/AGENTS.md/g
s/CLAUDE\.md/AGENTS.md/g
