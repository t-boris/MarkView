package dispatch

type Worker interface {
    Apply() bool
}

type Local struct{}
type Remote struct{}
type Unrelated struct{}

func (worker Local) Apply() bool {
    return true
}

func (worker Remote) Apply() bool {
    return false
}

func (worker Unrelated) Apply(code int) bool {
    return code > 0
}

func Run(worker Worker, ready bool) bool {
    if ready {
        return worker.Apply()
    }
    return false
}
