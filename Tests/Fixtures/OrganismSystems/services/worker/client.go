package worker

func reserveStock() {
    conn.Invoke(ctx, "/shop.Stock/Reserve", req, resp)
    net.Dial("unix", "/tmp/shop.sock")
}
