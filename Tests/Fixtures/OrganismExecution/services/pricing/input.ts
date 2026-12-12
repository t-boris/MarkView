button.addEventListener("click", refreshQuote)
function refreshQuote() {
    const sku = process.argv[2]
    child_process.spawn("quote", [sku])
    process.stdout.write(sku)
}
