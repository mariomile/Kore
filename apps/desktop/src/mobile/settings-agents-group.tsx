import { useState, type ReactElement } from 'react'
import { AgentMark } from '@/components/settings/agent-destinations'
import { AgentList } from '@/components/settings/agent-list'
import {
  AgentConnectSteps,
  connectTargetHead,
  type ConnectTarget,
} from '@/components/settings/agent-connect-steps'
import { AgentsKoreLink } from '@/components/settings/agents-kore-link'
import { useKoreCloudAgents } from '@/components/settings/use-kore-cloud-agents'
import { Drawer, DrawerBody, DrawerContent, DrawerTitle } from '@/components/ui/drawer'
import { SettingsGroup } from '@/mobile/settings-list'
import { useGraph } from '@/providers/graph-provider'

/**
 * The iPhone Connect Agents page: the Mac's page in the phone's language.
 * The Kore link and the phone's key on top to copy into any app, then the
 * same list with whether each agent has Kore. Tapping one opens its steps
 * in a sheet; Kore's approval page takes the phone's own key, so an agent
 * is connected from here end to end. Coding agents get Kore Cloud's link,
 * since they run on a computer.
 */
export function MobileAgentsGroup(): ReactElement | null {
  const { graph } = useGraph()
  if (graph === null) {
    return null
  }
  return <MobileAgents graphRoot={graph.root} />
}

function MobileAgents({ graphRoot }: { graphRoot: string }): ReactElement {
  const [target, setTarget] = useState<ConnectTarget | null>(null)
  // Kept after close, so the sheet keeps its content while it slides away.
  const [shown, setShown] = useState<ConnectTarget | null>(null)
  const cloud = useKoreCloudAgents(graphRoot, target !== null)
  const head = shown !== null ? connectTargetHead(shown) : null

  function open(next: ConnectTarget): void {
    setShown(next)
    setTarget(next)
  }

  return (
    <>
      {cloud.connection !== undefined ? (
        <SettingsGroup>
          <AgentsKoreLink connection={cloud.connection} />
        </SettingsGroup>
      ) : null}
      <SettingsGroup
        header="Agents"
        footer="Tap an agent to connect it. You can do it all from here."
      >
        <AgentList
          className="flex flex-col p-1"
          agents={cloud.agents}
          codingDetail="On your computer"
          onOpen={open}
        />
      </SettingsGroup>
      <Drawer
        open={target !== null}
        onOpenChange={(isOpen) => {
          if (!isOpen) {
            setTarget(null)
          }
        }}
      >
        <DrawerContent aria-label={head !== null ? `Connect ${head.name}` : 'Connect'}>
          {shown !== null && head !== null ? (
            <>
              <DrawerTitle className="flex items-center gap-3">
                <AgentMark path={head.path} />
                Connect {head.name}
              </DrawerTitle>
              <DrawerBody className="flex flex-col gap-4">
                <p className="px-1 text-[15px] text-pretty text-text-secondary">
                  {head.description}
                </p>
                <AgentConnectSteps target={shown} cloud={cloud} local={null} />
              </DrawerBody>
            </>
          ) : null}
        </DrawerContent>
      </Drawer>
    </>
  )
}
