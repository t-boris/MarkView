"""The Cockpit end-to-end scenarios: plan, probe script and checks. Run by e2e.py.

S5   happy path, the base run (no supervisor involved)
S7   an agent asks one question and gets the supervisor's answer; logged in the run, shown in the tab
S8   a question about deploying to production is answered "outside the plan"
S9   the supervisor control is off: the person answers the step's question on its card
S10  a repeated question is answered once; the 25-question cap; a new step starts a new count
S11  the supervisor fails (exit, garbage, once): the agent gets the instruction to decide alone, the run goes on
S12  a wrong ticket, from inside a step and from a process outside any step
S13  a step's model reaches the agent's command line; the run records a timeline with times
S14  pictures of both screens (plan, step editor, running, finished, each tab) for a look; checks only that the run finished
S15  the instrument panel: a lever switched off mid-step refuses the agent's next call, a note reaches the supervisor and the next step
S16  the instrument panel with a failed step and a paused run (lamps, banners, Pause)
S17  the toolbar marks of the singleton tabs: current, open in the background, closed
S18  the assistant's title names the run (plan screen, run header, run list) instead of the goal the person typed
S25  a step stops for the owner's approval: the supervisor decides in their place, the step is retried with its decision, a step that
     spends money is parked for the owner; while a later step runs the owner talks to the supervisor and the decision reaches the
     step after it; the run finishes with one item waiting
S26  the supervisor gives no usable answer twice: the run waits for the owner, saying why, with "Ask the supervisor again"
S27  S25 with the real model deciding (the person's own `claude` sign-in): it decides the backups itself and parks the domain purchase,
     which spends money, and the run finishes. Costs model calls: run it by name
"""
import scenarios_agent, scenarios_decider, scenarios_panel, scenarios_screens, scenarios_supervisor

ALL = {}
for _group in (scenarios_screens, scenarios_supervisor, scenarios_panel, scenarios_agent, scenarios_decider):
    ALL.update(_group.SCENARIOS)
