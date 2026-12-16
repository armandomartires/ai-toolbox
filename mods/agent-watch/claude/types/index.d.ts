// The $.state contract: every $.state key a hooks module reads or writes is
// declared here, under the mod's plugin name. The file exports types only.

/** One subagent of the session, as the pane shows it. */
export type AgentRow = {
  /** The engine's id, as `$.agent.list()` and the loop's events carry it. */
  id: string
  /** The agent whose loop spawned it; absent when the main loop did. */
  parentId?: string
  /** The type it was spawned as: `Explore`, `general-purpose`, ... */
  type: string
  /** The Agent call's few-word description of its task. */
  description: string
  /** What SendMessage addresses it by; a task-orchestrator worker's is its task id. */
  name?: string
  /** The plugin whose spawn started it, as `$.agent.list()` says. */
  spawnedBy?: string
  /** The Workflow run it belongs to: `agent.spawn`'s `workflow.runId`. */
  runId?: string
  /** Its `AgentStatus` word; a word the mod does not know is shown as is. */
  status: string
  /** Set when its own `turn.complete` ended it, so a list that lags does not reopen it. */
  isTurnEnded?: true
  /** A teammate: its turn ends in `idle`, not an end, so only the list ends it. */
  isTeammate?: true
  startedAt: number
  /** Set once the status left the active ones. */
  endedAt?: number
  /** The model it resolved to, from the spawn's answer. */
  model?: string
  /** Tool calls that ended in its loop. */
  calls: number
  /** Tokens of its turns so far, the four usage counts summed. */
  tokens: number
  /** Its turns' usage summed, split the way it is priced (S019.T023). */
  usage?: UsageSplit
  /** US dollars at list prices over its turns the price table knows (hooks/price.ts); absent until one is priced. */
  usd?: number
  /** Its turns on a model the price table does not know. */
  unpricedTurns?: number
  /** Its turns' tokens and priced dollars by model (`modelKey`), so a loop that changed model is split (`/agent-watch cost`). */
  byModel?: ByModel
  /** The tool call in flight in its loop, if any. */
  activity?: Activity
  /** Its own task list, from the task tools called in its loop. */
  tasks?: Task[]
  /** Set once its failure or stop was toasted; on the row, so it survives a hot reload. */
  isAlerted?: true
}

/** Turn usage split the way it is priced (hooks/price.ts `UsageSplit`). */
export type UsageSplit = { input: number; output: number; cacheRead: number; cacheWrite: number; cacheWrite1h: number }

/** The main loop's own turns: what they spent, as a row keeps a subagent's (S019.T023). */
export type MainSpent = { model?: string; usage?: UsageSplit; usd?: number; unpricedTurns?: number; byModel?: ByModel }

/** Tokens and priced dollars by model id (`opus-5-5`); `usd` absent for a model the price table does not know. */
export type ByModel = Record<string, { tokens: number; usd?: number; /** A turn of it was priced low (a long-prompt tier it may have passed): `usd` is at least what it cost. */ isLowerBound?: true }>

/** A tool call in flight: the tool, its main argument cut short, and when it started. */
export type Activity = { tool: string; detail: string; since: number }

export type TaskStatus = 'pending' | 'in_progress' | 'completed'

/** One step of Claude's live task list, as the band counts it. */
export type Task = { id: string; text: string; status: TaskStatus }

/** A Workflow tool run: a sub-session whose members are the agents its script starts. */
export type WorkflowRun = {
  /** The run's id, `wf_...`. */
  id: string
  /** The script's `meta.name`; `workflow` until the tool's result names it. */
  name: string
  /** The loop whose Workflow call started it; absent for the main loop. */
  ownerId?: string
  startedAt: number
}

/** The state of a background task: the notification's words, `killed` for a stop. */
export type BackgroundStatus = 'running' | 'completed' | 'failed' | 'killed'

/** A background shell or monitor of a loop (ADR-0049): a member of the session that owns that loop. */
export type BackgroundTask = {
  /** The engine's task id: Bash's `backgroundTaskId`, Monitor's `taskId`. */
  id: string
  kind: 'shell' | 'monitor'
  /** The call's description, else its command cut short. */
  description: string
  command?: string
  /** The subagent whose loop started it; absent for the main loop. */
  ownerId?: string
  /** It dies with its owner's final answer, so no notification can follow. */
  endsWithOwner?: true
  status: BackgroundStatus
  /** The exit code its notification named, when it did. */
  exitCode?: number
  startedAt: number
  endedAt?: number
  /** The run's known steps, from `step n/m <label> <ok|FAIL>` lines a Monitor's events carried (ADR-0049). */
  steps?: BackgroundSteps
  /** A monitor's: the shell it watches (its command names that shell's id), which takes its steps; the monitor is then no row. */
  linkedTo?: string
}

/** A run's step progress: the highest step reported, of how many, and the first step that failed. */
export type BackgroundSteps = {
  done: number
  total: number
  /** The label of the first step reported `FAIL` (`step 2` when it had none). */
  failed?: string
  /** The label of the latest step reported. */
  last?: string
}

// MIRROR of mods/task-orchestrator/claude/types/index.d.ts, its one owner: the part of
// its contract agent-watch reads, and never writes. Each `Orch<Name>` below is
// the owner's `<Name>`, every field copied verbatim, so a change there fails
// the gate (scripts/check-mods.py, rule 8) until this agrees.
export type OrchPolicy = 'economy' | 'balanced' | 'quality'

export type OrchRole =
  | 'utility'
  | 'scout'
  | 'investigator'
  | 'documentation'
  | 'builder'
  | 'tester'
  | 'reviewer'
  | 'planner'
  | 'debugger'
  | 'risk-reviewer'
  | 'frontier-specialist'

export type OrchTaskStatus = 'queued' | 'running' | 'completed' | 'partial' | 'blocked' | 'failed' | 'cancelled'

export type OrchSettings = { model: string; effort: string }

export type OrchTask = {
  id: string
  role: OrchRole
  objective: string
  deps: string[]
  status: OrchTaskStatus
  requested: OrchSettings
  observed?: OrchSettings & { at: number }
  agentId?: string
  /** The agents of a retried task's earlier attempts, oldest first (task-orchestrator writes it on a retry). */
  priorAgentIds?: string[]
  /** `session`: a Code-tab session the coordinator started (ADR-0050); absent or `subagent`: a subagent. */
  runAs?: 'subagent' | 'session'
  /** The session's id (`local_<uuid>`), parsed from the coordinator's `start_session` result. */
  sessionId?: string
  createdAt: number
  startedAt?: number
  endedAt?: number
}

/** The figures a session keeps in the store for the sessions above it (ADR-0076): the row atoms, and the part of task-orchestrator's run its tree reads. */
export type KeptFigures = {
  /** The engine's id of the session that kept them: its store key is `agent-watch:rows:<sessionId>`. */
  sessionId: string
  agents: AgentRow[]
  tasks: Task[]
  runs: WorkflowRun[]
  tones: Record<string, number>
  background: BackgroundTask[]
  /** The main loop's spend; absent on rows 0.13.6 or earlier wrote. */
  main?: MainSpent
  /** task-orchestrator's ledger as mirrored below, and its policy; absent on rows 0.15.1 or earlier wrote. */
  ledger?: OrchTask[]
  policy?: OrchPolicy
  /** When the rows were last written; the newest of those one session id left wins. */
  savedAt?: number
}

/** A session this session started, directly or through another (ADR-0076): the app's own words about it, and the rows it kept. */
export type FamilyMember = {
  /** The app's id for it, `local_<uuid>`: what `startedBy` and a session's kept `hostId` name. */
  id: string
  /** The app's id of the session that started it: this session, or another member. */
  startedBy: string
  title: string
  /** The app's state word: `needs_input`, `failed`, `working`, `unread`, `idle`; absent when it says none. */
  state?: string
  /** Its process is alive, or it runs. */
  isLive: boolean
  isArchived: boolean
  lastActivityAt?: number
  /** What it kept in the store; absent when the store holds none under its id (another host, an older mod copy), and it is then drawn by name. */
  rows?: KeptFigures
}

declare module 'claude-code' {
  interface PluginState {
    'agent-watch': {
      agents: AgentRow[]
      /** The sessions this one started, and theirs, from the app's list joined to the store's rows (ADR-0076); empty where the app's tools are missing. */
      family: FamilyMember[]
      /** The main loop's own turns' spend, the centre's share of the session's cost. */
      main: MainSpent
      /** The clock the elapsed times are drawn against. */
      now: number
      /** The rows the person dragged this mod's panels' bodies to, by pane, handle and surface (design.tsx `heldOf`); a panel not listed sizes itself (ADR-0053). */
      panelRows: Record<string, number>
      /** The animation frame, moved on a tick while an agent runs. */
      frame: number
      /** Claude's live task list, from TodoWrite, TaskCreate/TaskUpdate or the desktop app's plan. */
      tasks: Task[]
      /** The Workflow runs of the session, oldest first. */
      runs: WorkflowRun[]
      /** The session's background shells and monitors, oldest first. */
      background: BackgroundTask[]
      /** Each sub-session's tone, an index into SESSION_TONES, fixed when it first became one. */
      tones: Record<string, number>
      /** The key of the Sessions row a press selected (an arc, a session or an agent); null selects none and the panel shows this session. */
      selected: string | null
      /** The Sessions hierarchy list is folded to this session's row and its toggle (the chart, KPI row and selected panel stay). */
      listCollapsed: boolean
      /** The AGENT TYPES section is folded to its toggle; folded by default (S019.T023). */
      typesCollapsed: boolean
    }
    'task-orchestrator': {
      enabled: boolean
      policy: OrchPolicy
      ledger: OrchTask[]
    }
  }
}
