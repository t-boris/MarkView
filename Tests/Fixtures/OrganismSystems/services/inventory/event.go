package inventory
import (
    "example.com/shop/packages/shared"
    "github.com/nats-io/nats.go"
)
func publish(nc *nats.Conn, id string, topic string) {
    shared.Normalize(id)
    nc.Publish("stock.new", []byte(id))
    nc.Publish("stock.old", []byte(id))
    nc.Publish(topic, []byte(id))
}
