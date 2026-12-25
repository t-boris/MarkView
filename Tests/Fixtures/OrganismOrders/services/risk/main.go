package main
// Command risk runs the risk service.
import (
    "example.com/desk/packages/natsutil"
    "example.com/desk/packages/subjects"
    "example.com/desk/services/risk/ledger"
)

func main() {
    nc, _ := natsutil.Connect("nats://localhost:4222")
    nc.Subscribe(subjects.SubjectOrderCreated, onOrderCreated)
}

func onOrderCreated(msg *Msg) {
    ledger.Record(string(msg.Data))
    approve(msg)
}

func approve(msg *Msg) {
    msg.Conn.Publish(subjects.SubjectRiskApproved, msg.Data)
}
