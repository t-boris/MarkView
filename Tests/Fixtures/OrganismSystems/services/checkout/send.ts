import { OrderRequest, Footnote } from '../../packages/contracts/order'
type Label = string
interface Preview {
    label: Label
}
function send(order: OrderRequest, preview: Preview) {
    fetch("/inventory", {method: "POST", body: JSON.stringify(order)})
    mvBridge.send("addOrder", order)
    ipcRenderer.send("receipt", order)
    channel.sendToQueue("jobs", order)
}
let note: Footnote
