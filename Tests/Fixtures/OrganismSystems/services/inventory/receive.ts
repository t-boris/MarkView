import { OrderRequest } from '../../packages/contracts/order'
app.post("/inventory", accept)
function accept(order: OrderRequest, res: Response) {
    res.json(order)
}
ipcMain.on("receipt", show)
channel.consume("jobs", work)
function show(order: OrderRequest) {}
function work(order: OrderRequest) {}
