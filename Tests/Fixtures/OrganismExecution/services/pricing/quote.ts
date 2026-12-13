interface QuoteRequest {
    sku: string
}
interface Quote {
    price: number
}
app.post("/price", price)
app.get("/preview", preview)
async function price(input: QuoteRequest, res: Response) {
    if (!validatePayload(input)) {
        return res.sendStatus(400)
    }
    if (!authenticate(input)) {
        return res.sendStatus(401)
    }
    if (!authorize(input)) {
        return res.sendStatus(403)
    }
    const response = await fetch("https://quotes.example/price", {method: "POST", body: JSON.stringify(input)})
    const quote: Quote = await response.json()
    return res.json(quote)
}
function preview(input: QuoteRequest, res: Response) {
    return res.json(input)
}
function requireAuth() {
    return false
}
