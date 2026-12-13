const preview = new LRUCache({ max: 100 })
const report = "last-order.txt"
setInterval(refresh, 5000)
fs.watch(report, reload)
function reload() {
    fs.readFileSync(report)
}
function refresh() {
    shop.query("SELECT total FROM sales.orders WHERE order_id = 17")
    shop.query("SELECT total FROM sales.orders WHERE order_id = 42")
    preview.set(42, true)
    fs.writeFileSync(report, preview.get(42))
}
