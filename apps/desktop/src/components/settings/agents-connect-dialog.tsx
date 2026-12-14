import type { ReactElement } from 'react'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog'
import { AgentMark } from './agent-destinations'
import { AgentConnectSteps, connectTargetHead, type ConnectTarget } from './agent-connect-steps'
import type { KoreCloudAgents } from './use-kore-cloud-agents'
import type { LocalApps } from './use-local-apps'

/** The Mac's Connect Agents sheet: one agent's steps and status, in a dialog. */
export function AgentsConnectDialog({
  target,
  onOpenChange,
  cloud,
  local,
  onSetUpCloud,
}: {
  target: ConnectTarget | null
  onOpenChange: (open: boolean) => void
  cloud: KoreCloudAgents
  local: LocalApps
  onSetUpCloud: () => void
}): ReactElement {
  const head = target !== null ? connectTargetHead(target) : null
  return (
    <Dialog open={target !== null} onOpenChange={onOpenChange}>
      <DialogContent className="w-120">
        {target !== null && head !== null ? (
          <>
            <DialogHeader className="items-start gap-3">
              <AgentMark path={head.path} large />
              <DialogTitle>Connect {head.name}</DialogTitle>
              <DialogDescription>{head.description}</DialogDescription>
            </DialogHeader>
            <AgentConnectSteps
              target={target}
              cloud={cloud}
              local={local}
              onSetUpCloud={onSetUpCloud}
            />
          </>
        ) : null}
      </DialogContent>
    </Dialog>
  )
}
