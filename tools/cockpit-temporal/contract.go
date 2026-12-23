package cockpit

const maxStepRecoveryAttempts = 3

// maxGroupMembers is the most steps one group runs at the same time; the app allows no more (CockpitPlan.groupLimit).
const maxGroupMembers = 3

// StepRecovery describes a bounded recovery attempt authorized by the approved plan when a prerequisite fails.
type StepRecovery struct {
	Assignment  string `json:"assignment"`
	MaxAttempts int    `json:"maxAttempts"`
}

// Plan is the already reviewed process. The fingerprint ties a start signal to the reviewed plan.
type Plan struct {
	Fingerprint     string   `json:"fingerprint"`
	Goal            string   `json:"goal"`
	Controls        string   `json:"controls"`
	SuccessCriteria []string `json:"successCriteria"`
	Steps           []Step   `json:"steps"`
	InitialResults  []Entry  `json:"initialResults,omitempty"`
}
type Step struct {
	ID                  string        `json:"id"`
	Title               string        `json:"title"`
	Agent               string        `json:"agent"`
	Assignment          string        `json:"assignment"`
	CompletionCondition string        `json:"completionCondition"`
	Prerequisite        bool          `json:"prerequisite"`
	QAScenarioID        string        `json:"qaScenarioID,omitempty"`
	Recovery            *StepRecovery `json:"recovery,omitempty"`
	// Group labels the adjacent steps that run at the same time; empty for a step that runs on its own.
	Group string `json:"group,omitempty"`
}
type Start struct {
	Fingerprint string `json:"fingerprint"`
	Step        int    `json:"step"`
	// Kept names the members of the starting group that passed before an interruption: they do not run again.
	Kept []string `json:"kept,omitempty"`
}
type Revision struct {
	ExpectedFingerprint string `json:"expectedFingerprint"`
	Plan                Plan   `json:"plan"`
	Step                int    `json:"step"`
}
type Result struct {
	Passed                 bool      `json:"passed"`
	Detail                 string    `json:"detail"`
	Build                  string    `json:"build"`
	ScenarioID             string    `json:"scenarioID,omitempty"`
	QARunID                string    `json:"qaRunID,omitempty"`
	Progress               *Progress `json:"progress,omitempty"`
	Interrupted            bool      `json:"interrupted,omitempty"`
	NeededInput            string    `json:"neededInput,omitempty"`
	RecoveryAttempt        int       `json:"recoveryAttempt,omitempty"`
	NextRecoveryAssignment string    `json:"nextRecoveryAssignment,omitempty"`
	FailureCause           string    `json:"failureCause,omitempty"`
	NextRecoveryReadOnly   bool      `json:"nextRecoveryReadOnly,omitempty"`
	PauseForOwner          bool      `json:"pauseForOwner,omitempty"`
	// ContinuedAfterFailure marks a failed step after which the run went on to the next step (a step that is not a prerequisite).
	ContinuedAfterFailure bool `json:"continuedAfterFailure,omitempty"`
}
type Progress struct {
	PassNumber       int               `json:"passNumber"`
	Activity         string            `json:"activity"`
	ScenarioCoverage []string          `json:"scenarioCoverage"`
	Bugs             []string          `json:"bugs"`
	Fixes            []string          `json:"fixes"`
	LatestChange     string            `json:"latestChange"`
	Blockers         []string          `json:"blockers"`
	BuildLogPath     *string           `json:"buildLogPath,omitempty"`
	CriteriaResults  []CriterionResult `json:"criteriaResults,omitempty"`
	ResolvedFailures []string          `json:"resolvedFailures,omitempty"`
}
type CriterionResult struct {
	Criterion string `json:"criterion"`
	Met       bool   `json:"met"`
	Evidence  string `json:"evidence"`
}
type Entry struct {
	StepID          string `json:"stepID"`
	PlanFingerprint string `json:"planFingerprint"`
	Result          Result `json:"result"`
}
type StepTask struct {
	Step             Step     `json:"step"`
	PlanFingerprint  string   `json:"planFingerprint"`
	Goal             string   `json:"goal"`
	Controls         string   `json:"controls"`
	SuccessCriteria  []string `json:"successCriteria"`
	PriorResults     []Entry  `json:"priorResults"`
	IsFinalStep      bool     `json:"isFinalStep"`
	RecoveryAttempt  int      `json:"recoveryAttempt,omitempty"`
	RecoveryReadOnly bool     `json:"recoveryReadOnly,omitempty"`
	// ContinuesAfterFailure tells the host, before the step runs, that the run goes on if this step fails, so the run record
	// follows the workflow's decision instead of making its own.
	ContinuesAfterFailure bool `json:"continuesAfterFailure,omitempty"`
	// GroupMembers lists the steps started together with this one, this one included, in plan order; empty when it runs alone.
	GroupMembers []string `json:"groupMembers,omitempty"`
}
type State struct {
	Status             string  `json:"status"`
	Current            int     `json:"current"`
	Reason             string  `json:"reason"`
	NeededInput        string  `json:"neededInput,omitempty"`
	RecoveryAttempts   int     `json:"recoveryAttempts,omitempty"`
	Fingerprint        string  `json:"fingerprint"`
	PendingFingerprint string  `json:"pendingFingerprint"`
	Results            []Entry `json:"results"`
}
