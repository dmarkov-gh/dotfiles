import { CommandBlock, Dot, Empty, RowAge, Section, Tag } from '../../../../ui/src/sdk'

import type { Board, FeatureRow, Tone } from '../../../../ui/src/sdk'

type Finding = {
  id: string
  area: string
  severity: string
  title: string
  file: string
  evidence: string
  source: string
  action: string
}

type Report = {
  fix: string
  rerun: string
  checked_at: string | null
  stale: boolean
  error: string
  unchecked: string[] | null
  findings: Finding[] | null
}

const isReport = (v: unknown): v is Report => typeof v === 'object' && v !== null && 'rerun' in v

const TONE: Record<string, Tone> = { high: 'fail', medium: 'you' }

const RANK = ['high', 'medium', 'low']

function FindingRow({ f }: { f: Finding }) {
  const tone = TONE[f.severity] ?? 'idle'
  return (
    <div className="flex min-w-0 gap-2.5 border-t border-line px-3 py-2.5">
      <span className="mt-1 flex size-4 flex-none justify-center">
        <Dot tone={tone} />
      </span>
      <div className="flex min-w-0 max-w-[60rem] flex-1 flex-col gap-1 text-[12.5px] break-words">
        <div className="text-[13px] leading-snug font-medium">{f.title}</div>
        <div className="flex min-w-0 flex-wrap items-baseline gap-x-2 gap-y-1 text-[11.5px] text-mute">
          <Tag tone={tone}>{f.severity}</Tag>
          <span>{f.area}</span>
          <span className="min-w-0 font-mono break-all">{f.file}</span>
        </div>
        <div>
          <span className="text-mute">To do: </span>
          {f.action}
        </div>
        <details className="text-mute">
          <summary className="cursor-pointer text-[11.5px] hover:text-fg">Why</summary>
          <p className="mt-1">{f.evidence}</p>
          {f.source.startsWith('https://') && (
            <a href={f.source} target="_blank" rel="noreferrer" className="break-all text-accent hover:underline">
              {f.source}
            </a>
          )}
        </details>
      </div>
    </div>
  )
}

export default function DotfilesPage({ b }: { f: FeatureRow; b: Board }) {
  const r = Object.entries(b).find(([k]) => k === 'dotfiles_report')?.[1] as unknown
  if (!isReport(r))
    return (
      <Section id="local-dotfiles" title="Findings" fixed flush>
        <Empty>The audit has not been read yet.</Empty>
      </Section>
    )
  const findings = [...(r.findings ?? [])].sort((x, y) => RANK.indexOf(x.severity) - RANK.indexOf(y.severity))
  const unchecked = r.unchecked ?? []
  const broken = !!r.error || r.stale
  return (
    <Section id="local-dotfiles" title="Findings" count={findings.length} fixed flush>
      <div className="flex min-w-0 flex-col gap-2 px-3 py-2.5 text-[12.5px]">
        <div className="text-mute">
          Last checked{' '}
          {r.checked_at ? <RowAge ts={Math.floor(Date.parse(r.checked_at) / 1000)} className="text-fg" /> : 'never'}
        </div>
        {broken && (
          <div className="flex flex-col gap-1.5">
            <div className="t-fail break-words text-[var(--t)]">
              {r.error ? 'The last audit failed: ' + r.error : 'The audit is overdue'}
            </div>
            <div className="text-mute">patrol tries again by itself. To audit now, run in a terminal:</div>
            <CommandBlock command={r.rerun} />
          </div>
        )}
        {unchecked.map(u => (
          <div key={u} className="break-words text-mute">
            Not checked, tried again within hours: {u}
          </div>
        ))}
        {findings.length > 0 && (
          <div className="flex flex-col gap-1.5">
            <div>
              To fix them, run in a terminal. Claude goes through the list, you pick fix, later or mute for each:
            </div>
            <CommandBlock command={r.fix} />
          </div>
        )}
        {!findings.length && !broken && !unchecked.length && (
          <div className="t-done text-[var(--t)]">No open findings</div>
        )}
      </div>
      {findings.map(f => (
        <FindingRow key={f.id} f={f} />
      ))}
    </Section>
  )
}
