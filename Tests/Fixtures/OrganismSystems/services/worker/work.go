package worker
import (
    "example.com/shop/packages/shared"
    "github.com/nats-io/nats.go"
)
func start(nc *nats.Conn, topic string) {
    nc.Subscribe("stock.*", audit)
    nc.QueueSubscribe("stock.new", "jobs.fast", reserve)
    nc.QueueSubscribe("stock.new", "jobs.fast", backfill)
    nc.Subscribe(topic, audit)
    nc.Subscribe("other.incoming", audit)
}
func audit(msg *nats.Msg) {
    shared.Normalize(string(msg.Data))
}
func reserve(msg *nats.Msg) {}
func backfill(msg *nats.Msg) {}
