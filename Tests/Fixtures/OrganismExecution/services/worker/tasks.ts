app.post("/check", check)
async function check(request: Request) {
    if (request.ready) {
        await Promise.all([quote(), reserve()])
        queueMicrotask(notify)
    } else {
        reject()
    }
    return finish()
}
async function quote() {
    return 10
}
async function reserve() {
    return true
}
function notify() {
    finish()
}
function reject() {
    return false
}
function finish() {
    return true
}
