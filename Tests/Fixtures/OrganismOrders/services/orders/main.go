package main
// Command orders runs the orders service.
import (
    "example.com/desk/packages/natsutil"
    "example.com/desk/packages/subjects"
    "example.com/desk/packages/types"
)

func main() {
    nc, _ := natsutil.Connect("nats://localhost:4222")
    submit(nc, types.Order{ID: "1"}); reject(nc, "0")
}

func submit(nc Publisher, order types.Order) {
    nc.Publish(subjects.SubjectOrderCreated, []byte(order.ID))
}
