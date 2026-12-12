export function migrate() {
    shop.exec("CREATE TABLE sales.orders (order_id INT PRIMARY KEY, total INT)")
}
export function store() {
    shop.exec("BEGIN")
    shop.exec("INSERT INTO sales.orders (order_id, total) VALUES (42, 100)")
    shop.exec("COMMIT")
}
export function amend() {
    shop.exec("UPDATE sales.orders SET total = 101 WHERE order_id = 42")
}
