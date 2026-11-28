---
name: academic-writing-install
description: Install or set up wise-writing on this machine. Use when the user says "install wise-writing", "install https://github.com/DeepWaterIMR/wise-writing", "set up wise-writing", or first asks to write an academic document and the pack is not installed. Clones the repo, installs the skills globally for every agent on the machine, and verifies the toolchain.
metadata:
  version: "0.2.0"
license: MIT
---

<!-- pack-resources:start -->
**Pack resources:** the `wise-writing` root is `~/.wise-writing/config.json` → `academic_writing_path`, else `~/.fiskwise/config.json` →
`components.wise-writing.path`, else the checkout containing this skill. Paths such as `knowledge/`
and `project-template/` are relative to that root, never `../../` from a skills folder; resolve
links that leave this skill's folder against the source skill there. Use absolute paths.
<!-- pack-resources:end -->


# Install wise-writing

Goal: get wise-writing working **once per machine** so it is available in **every**
project — not copied into each repository. Work through the steps in order.

> Trigger: the user prompts *"install https://github.com/DeepWaterIMR/wise-writing"*, or
> asks to write an academic document and the pack is not there.

There is no privacy gate: this pack holds instructions and templates, never data. If the
project also needs IMR Biotic data, install [BAIT](https://github.com/DeepWaterIMR/BAIT),
which does have one.

## Step 1 — Locate or clone

1. **Look for an existing install before cloning.**
   - Read `~/.wise-writing/config.json` first and use its `academic_writing_path`. For
     migration, also check `~/.academic-writing/config.json`; both files use the compatible
     `academic_writing_path` key. Prefer the new file when both exist.
   - A directory containing `AGENTS.md`, `CLAUDE.md`, and
     `skills/academic-writing-install/SKILL.md` is a valid install. Reuse it.
   - Otherwise search the likely places — the home directory, a projects or code folder, any
     path the user has mentioned.
   - If you cloned a second copy during this attempt before finding the configured one, remove
     the duplicate once you have checked it has no uncommitted changes.
2. **If found, reuse it.** Report `git -C "<path>" status --short --branch`, then continue
   from Step 2.
3. **If not found, ask where to clone.** Suggest the user's usual code folder, or
   `~/Documents/wise-writing`.
4. **🔒 Never install at a filesystem root or a system directory.** Refuse `/`, a bare drive
   letter such as `C:\`, `/usr`, `/opt`, `C:\Windows`, `C:\Program Files`. Some users drop
   repositories straight into `C:\`; do not allow it. Propose a location under the home
   directory and explain that it is a permissions and security problem, not a preference.
5. **Clone:**

   ```bash
   git clone https://github.com/DeepWaterIMR/wise-writing "<chosen-path>"
   git -C "<chosen-path>" config --get core.hooksPath   # empty → enable the pack hook:
   git -C "<chosen-path>" config core.hooksPath .githooks
   ```

   The last line enables the version-stamping hook, so a user who contributes back gets the
   version bump for free. Run it only when the check prints nothing or `.githooks`: any other
   value is the user's own hook setup (global or local), which must not be displaced. Then tell
   the user the pack hook was not enabled, and why. In Fiskwise-managed mode, Fiskwise applies
   the same rule.

   If `git` is not installed, run
   [`../academic-toolchain-setup/SKILL.md`](../academic-toolchain-setup/SKILL.md) first.

## Step 2 — Install the skills globally

Sync this pack's skill folders individually into the user-level skills directories the
machine's agents use. Claude Code reads `~/.claude/skills/`; Codex and other supported agents
use `~/.agents/skills/`.

Install each current folder under this repository's `skills/`, including the shared
`r-code-style`, `r-package-setup`, and `quarto-reporting` skills. For each skill, leave a
destination symlink in place when it resolves to that source skill; repository updates then
appear automatically. Skip any source and destination that resolve to the same path. If a
differing directory or link already occupies that skill's destination, move that single entry
to a timestamped backup before copying the source skill folder there. Never copy or rsync a
pack tree onto itself, delete a skills root, or touch unrelated skill entries.

For a project-scoped install, or an agent that reads neither, copy into `.agents/skills/`
inside the project, or point that agent's instructions at `<path>/skills/`.

Each skill carries its own `references/` and `assets/`, so a per-skill recursive copy is
complete. There is no shared `knowledge/` directory to sync; `~/.claude/knowledge` is a single
global slot that BAIT already owns. Symlinking an individual skill folder is supported.

**Install only this pack's skills.** The shared R and Quarto skills now live here; BAIT keeps
the old skill paths as forwarding pointers. Leave BAIT's `biotic-*` and index-wise's `index-*`
skills alone. These instructions also work when wise-writing is installed without Fiskwise.

## Step 3 — Record the install

Write or merge `~/.wise-writing/config.json`. Existing installs in
`~/.academic-writing/config.json` remain readable during migration; preserve the compatible key:

```json
{
  "academic_writing_path": "<chosen-path>",
  "skills_synced_to": ["~/.claude/skills", "~/.agents/skills"],
  "installed_at": "<YYYY-MM-DD>"
}
```

`scaffold.R` reads this file to find the project template, so a project can be scaffolded from
anywhere on the machine.

## Step 4 — Verify the toolchain

```bash
git --version
R --version
quarto --version
```

Anything missing goes to
[`../academic-toolchain-setup/SKILL.md`](../academic-toolchain-setup/SKILL.md). A LaTeX
distribution is needed only for PDF output.

Then confirm the pack itself works, from the clone:

```r
source("<path>/scaffold.R")
scaffold_document("<path>/examples/config.yaml", tempfile("aw-check"), types = "manuscript")
```

It should report that it stamped the tokens and left no placeholders.

## Step 5 — Report

Tell the user:

- where the pack is installed, and its version from `<path>/VERSION`;
- which skills are now available, and which skills folders they were synced to;
- what the toolchain check found;
- how to start: *"Let's write a manuscript about … using wise-writing"*, or
  `/academic-manuscript`.

## Done

If anything failed, say which step and what the user has to do — an installer needing
administrator rights, a `PATH` that needs a new terminal, or a decision about where to clone.
