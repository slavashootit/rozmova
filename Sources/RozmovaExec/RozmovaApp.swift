import RozmovaCore

@main
struct RozmovaMain {
    @MainActor static func main() {
        RozmovaBootstrap.run()
    }
}
