# One Wisp, with jobs

Status, 2026-12-28: stages 1 to 4 are built on `feature/jobs-page`. Stage 4 is done once Wisp has been used for two
weeks without turning Buddies back on. Stage 5 has not been started.

## The decision

Wisp becomes one assistant that runs jobs. Buddies (characters with their own names, faces, chats and
memory) go away. What made them useful stays, and moves onto the job: its instructions, schedule, model,
tool limits and notes.

A job is something like "every weekday at 7, tell me what's due and what's on my calendar". You make one by
asking. You see them all on one page. When a job needs you, it waits.

**Not part of this plan:** agents that talk to each other, a mode that acts without asking, cloud-run jobs,
or changing the default model. Local stays the default.

## Why

- **It matches what other products do.** ChatGPT and Claude Cowork both use one assistant and one page of
  scheduled tasks. Rowboat stores a job as a name, instructions and triggers.
- **Small studies lean this way.** In a 19-person pilot, people preferred one assistant to choosing between
  several. A separate study of 30 people was split, so this is support, not proof.
- **More agents often do worse on step-by-step work.** One large comparison ranged from 81% better on work
  that splits up to 70% worse on sequential planning.
- **Wisp is most of the way there.** `Automation` already has a trigger, source, action, outputs and run
  history, and its `buddyID` is optional.

Sources are at the end.

## What it looks like

**Jobs page**, in three groups:

1. **Needs you**: waiting approvals and failed runs.
2. **Runs on its own**: jobs with a schedule or an event trigger, soonest first.
3. **When you ask**: manual jobs, each with a Run button.

A row shows the job's name, when it runs, and one line about the last result. Opening it shows:

| Field | Example |
|---|---|
| Does | Tell me what's due and what's on my calendar |
| When | Weekdays at 7:00 |
| Uses | Calendar, Canvas · on this Mac |
| Then | Shows in the notch |
| May | Only read |
| Notes | "Skip the band calendar" |
| History | Last runs, with results and errors |

At the bottom is one text box: **Ask about this, or change it**.

**Making a job.** You say "every Friday, list what I didn't finish". Wisp opens the existing draft card, says
the job back in plain words, and offers a test run that writes and sends nothing. Nothing is saved until you
press Save.

**Staying quiet.** "Nothing new" goes in the job's history. It does not open the notch or send a notification.

## What a job stores

Keep the `Automation` type and `automations.json`. Only the words on screen change. Renaming the type would
touch many files for no benefit, and `JobsEngine` already uses the name "Jobs" for Canvas and the checklist.

New fields, all optional so existing files still load:

| Field | Meaning | If missing |
|---|---|---|
| `modelSetting` | Which model runs it | Same model as Wisp |
| `toolLimits` | Allowed tool groups and connected apps | No extra limit; the "May" level still applies |
| `approvalLevel` | `readOnly`, `askMe` or `allowListed` | `readOnly` |
| `allowedActions` | Specific actions it may take without asking | None |
| `acknowledgedProvider` | Which cloud provider you agreed could read its private source | Ask again |

Notes live beside it in `job-notes/<job id>.md`, in the same format buddies use now.

Rules for the format:

- `Automation.swift` uses only Foundation so its tests compile alone. The new fields must be plain values,
  converted to `BuddyModelChoice` and `BuddyToolAccess` in the live wiring.
- An unknown `approvalLevel` must read as `readOnly`, never as something looser.
- **Do not add cases to the existing saved enums without tolerant decoding.** One unreadable entry makes
  `AutomationStore` treat the whole file as unreadable, and every job disappears from the app.

### What a run remembers

Each run starts fresh with four things: the instructions, the job's notes, its last successful result, and its
source data. The last three are marked as data, not instructions. A run does not see your main chat or other
jobs. That keeps private local information from drifting into a job that uses a cloud model.

## What a job may do

| Level | While you're away | When you press Run |
|---|---|---|
| **Only read** (default) | Read-only tools, as today | Read-only tools |
| **Ask me** | Prepares supported actions and leaves them waiting | Asks on the usual card |
| **Allowed actions** | Runs only the exact kinds you listed; prepares the rest | Same, and asks for the rest |

"Allowed actions" covers only small, recoverable changes, such as adding to one Reminders list. Anything
`ToolCallSafety` says must always ask can never be allowed in advance. That includes sending, deleting,
paying and inviting.

`Only read` is stricter than today for jobs you start by hand, which currently get the buddy's tools with
confirmation cards. Converted manual jobs should therefore start at **Ask me**, so they don't lose abilities.

## Approvals that wait

Today an approval card lasts 45 seconds, then counts as no. A second request while one is open is refused. An
unattended job avoids the problem by never being offered tools that need approval.

Making the 45 seconds longer would not work. A run is stopped after 10 minutes even while it waits, and it
would hold a background slot the whole time. So the run should finish, and the action should be saved.

**How it works**

1. A job reaches an action that needs approval.
2. Wisp prepares the real input first, for example turning "mom" into a person and number.
3. It saves that exact input to `held-actions.json` (0600) and tells the model: "Saved for approval. Not done."
4. The run ends. **Needs you** shows the action using the existing confirmation card.
5. You choose **Allow**, **Edit** (text fields only, as now) or **No**, with an optional note for next time.
6. Allow runs the saved input. No model runs again, so nothing can be reworded in between.

**Safety rules**

- **One approval, one run.** Mark it as running on disk before it starts. If Wisp quits midway, show "This may
  have happened. Check before trying again." Never retry it automatically.
- **Check again before running.** The job still exists, its limits still allow the tool, and the tool's
  definition hasn't changed. If any check fails, say why and don't run it.
- **Expire after 24 hours**, or sooner if the action has a time in it that has passed.
- **Limit the pile.** At most 3 per run and 10 in total. Identical ones are merged.
- **Clicks only at first.** A spoken "yes" answers the live card, never something in the waiting list.
- **Clean up.** Delete the saved input once it is resolved. Keep only the outcome in history.

**What can wait**

| Can be saved for later | Cannot |
|---|---|
| A text message to a resolved person | Clicking or typing in apps, which depends on what's on screen |
| A new reminder | Browser tasks |
| Later: one readable call to a connected app | Shortcuts, because the shortcut can change after approval |
| | Commands, deletes and payments |

Things in the right column stay unavailable to unattended runs. Email needs no new path: a job can prepare a
draft, and the existing composer's Send button remains the only way it leaves.

**Where it goes in the code**

- `AgentToolRegistry.invoke` uses one shared `ToolPermissionBroker`. Let a run pass its own through
  `AgentRunToolkit`, and add a broker that saves instead of asking.
- Add a "held" result beside approved and declined, so it isn't reported as a refusal.
- Run approved actions through a new method on the registry, so the registry stays the only place tools run.
- Reuse `ToolConfirmationCardBuilder`, `EditableConfirmationFields` and `WispInboxKind.approval`.

## What happens to buddies

Most of the conversion already happened. `AutomationMigrationRunner` has turned the jobs of buddies you made
into automations. What's missing is copying each buddy's settings onto them.

| Buddy has | Becomes |
|---|---|
| Name and job | Already an automation; keep its name |
| Model and tool limits | Copied to each of its jobs |
| Memory notes | Copied to each of its jobs |
| Personality | A line in the job's instructions, shown for you to keep or remove |
| Chat threads | A read-only **Past buddy chats** page |
| Attached files | Kept and listed; you choose which job needs them |
| Hidden | Its jobs are paused |
| Face, colour, mood | Dropped |
| Starter buddies | Not converted, since they have no standing job; useful ones become templates |
| Backup models | Dropped; automations don't use them today |
| Hand-offs and groups | Not converted automatically; listed for you to merge into one job |
| Workflow buddy steps | Become "Ask Wisp" steps with the same model and limits |
| Claude Code session runtime | Not converted; listed, because jobs don't support it today |

### Five traps

1. **Deleting a buddy changes its jobs.** `BuddyStore.deleteBuddy` leaves its automations running, and nothing
   warns you. This happens today. A job whose buddy is missing falls back to Wisp's own model and loses
   that buddy's tool limits (unattended runs still only read). If Wisp uses a cloud model, a local job quietly becomes a cloud one. Declared private sources
   are still checked, but that check is a yes/no flag, not tied to a provider. Settings must be copied **and
   verified** before any buddy is removed.
2. **Jobs without an owner get one.** `AutomationStore.add` and `update` assign a starter buddy when `buddyID`
   is empty. That has to stop before jobs can stand alone.
3. **A job could run twice.** The old buddy scheduler skips buddies whose schedules belong to automations.
   Keep that list until the old scheduler is deleted.
4. **A deleted job can come back.** If you delete an automation that came from a buddy's repeating job, that
   buddy goes back to the old scheduler at the next launch and runs it again. Deleting such a job must also
   switch off the buddy's schedule. Stage 1 needs this.
5. **`deleteBuddy` erases everything.** It removes the chats, notes and files too. Conversion must never call
   it; it should hide buddies and leave their files alone.

## Migration path

Each stage is its own branch and can ship alone. Don't start one until the last has been used for real.

### Stage 1: the Jobs page
- Add the Jobs page over `AutomationStore` and `AutomationRunHistoryStore`, with the three groups above.
- Say "job" instead of "automation" on screen.
- Buddies, Canvas, Study and Workflows stay where they are.
- Deleting a job that came from a buddy also turns off that buddy's old schedule.
- **Done when** every automation appears once, Run, pause, edit and delete work from
  the new page, and a deleted job stays gone after a relaunch.
- **Undo:** hide the page. The saved format doesn't change.

### Stage 2: jobs own their settings
- Add the new fields, notes and last-result context.
- A run uses the job's own setting first, then its buddy's, then Wisp's.
- Copy settings from buddies once. Back up `automations.json` first and record what was copied.
- Stop assigning a default buddy to new jobs.
- Ask again when a job's cloud provider changes.
- **Done when** a test proves that removing a buddy changes neither its jobs' model nor their tool limits.
- **Undo:** restore the backup. Buddy files are untouched.

### Stage 3: approvals that wait
- Add saved actions, starting with text messages and reminders only.
- Show them in Needs you and on the job.
- **Done when** the tests below pass, plus one real message is approved an hour after it was prepared.
- **Undo:** turn off **Ask me** for unattended runs. They go back to read-only.

### Stage 4: put buddies away
- Show a one-time review of what each buddy becomes and what can't be converted. Nothing changes until you
  confirm.
- Hide Buddies from the window, notch and menu bar. Add Past buddy chats.
- Give Canvas and Study a home: Canvas setup inside its job and in Connections, Study as its own page.
- Swap buddy faces for the Wisp mark. Keep Study's companion for now; it's a separate feature.
- **Done when** you've used Wisp for two weeks without needing to turn Buddies back on.
- **Undo:** a setting brings the Buddies page back.

### Stage 5: delete the code
- Convert workflow steps, then remove buddy views, delegation, groups, hand-offs, lanes and the old scheduler.
- Keep the user's buddy files on disk, and keep reading old `buddyID` and `buddyThreadMessage` values.
- Update `CLAUDE.md`, `README.md` and the site pages that mention buddies.
- **Undo:** none, short of the previous version. That is why it comes last.

Buddy and workflow code is about 15,000 lines, and 48 Swift files name the buddy types. Expect stage 5 to be
wide, so split it into several pull requests.

## Tests

Follow the repo's pattern: pure logic in `Tests/<Name>/` with a `run.sh`. Don't build with `xcodebuild` from
the terminal.

- **Settings:** old files load; an unknown approval level reads as read-only; a deleted buddy changes nothing.
- **Privacy:** changing provider asks again; notes and last results never cross into another job.
- **Conversion:** running it twice changes nothing; hidden buddies give paused jobs; each schedule fires once.
- **Saved actions:** exactly the saved input runs; it runs once; it expires; a changed tool is refused; a quit
  midway is never retried; edits can't change the recipient.
- **Limits:** a job can't fill the waiting list; deletes and payments are never saved for later.

Extend `AutomationEngine`, `AutomationMigration`, `EditableConfirmation`, `HostileProviderAttack` and
`WispInbox`. Add `JobSettings`, `HeldActions` and `BuddyToJob`.

## Later, if it proves useful

- **Questions.** A job that lacks something leaves a question in Needs you, and your answer starts a new run.
- **Offering a job.** When you ask for much the same thing several times, Wisp offers to schedule it.
- **Connected apps** in the list of actions that can wait.

## Open decisions

The plan assumes the first answer to each.

1. **Past buddy chats:** keep them read-only, or delete them after stage 4?
2. **Workflows:** keep the canvas as an advanced page, or retire it with Buddies?
3. **How long an approval waits:** 24 hours, or until you answer?

## Sources

Checked 2026-12-27. The projects below were read, not run.

- [Scheduled tasks in ChatGPT](https://help.openai.com/en/articles/10291617-scheduled-tasks-in-chatgpt)
- [Scheduled tasks in Claude Cowork](https://claude.com/docs/cowork/scheduled-tasks)
- [Rowboat](https://github.com/rowboatlabs/rowboat) (Apache-2.0): job format. Its background agent is told
  nobody can approve, yet may send messages. Don't copy that part.
- [Row-Bot](https://github.com/siddsachar/row-bot) (Apache-2.0): approval levels and notes per job
- [OpenClaw](https://docs.openclaw.ai/cron) (MIT): isolated runs, and offering to schedule repeated requests
- [Ambient agents, LangChain](https://www.langchain.com/blog/introducing-ambient-agents): notify, question, review
- [One Agent Too Many](https://arxiv.org/abs/2401.07123): the 19-person pilot, computer science participants
- [Study of 30 people in 14 teams](https://arxiv.org/abs/2509.11826): one general agent or several roles
- [Towards a Science of Scaling Agent Systems](https://arxiv.org/abs/2512.08296): when more agents help or hurt
- [Approve What, Exactly?](https://arxiv.org/abs/2610.21063): why an approval must be tied to the exact action
- [Claude Code auto mode](https://www.anthropic.com/engineering/claude-code-auto-mode): users accept 93% of prompts

If code is adapted from an Apache-2.0 project, credit it in `NOTICE`.
