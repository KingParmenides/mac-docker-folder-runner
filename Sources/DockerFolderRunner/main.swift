import AppKit
import Foundation

struct RunnerConfig: Decodable {
    let image: String?
    let mountPath: String?
    let dockerArguments: [String]?
    let containerCommand: [String]?
}

struct EffectiveConfig: Sendable {
    let image: String
    let mountPath: String
    let dockerArguments: [String]
    let containerCommand: [String]

    static let `default` = EffectiveConfig(
        image: "alpine:latest",
        mountPath: "/workspace",
        dockerArguments: [],
        containerCommand: [
            "sh",
            "-c",
            "echo 'Mounted folder:'; ls -la /workspace; echo; echo 'Container finished.'"
        ]
    )

    init(
        image: String,
        mountPath: String,
        dockerArguments: [String],
        containerCommand: [String]
    ) {
        self.image = image
        self.mountPath = mountPath
        self.dockerArguments = dockerArguments
        self.containerCommand = containerCommand
    }

    init(overrides: RunnerConfig?) {
        let defaults = EffectiveConfig.default

        self.image = overrides?.image?.isEmpty == false ? overrides!.image! : defaults.image
        self.mountPath = overrides?.mountPath?.isEmpty == false ? overrides!.mountPath! : defaults.mountPath
        self.dockerArguments = overrides?.dockerArguments ?? defaults.dockerArguments
        self.containerCommand = overrides?.containerCommand ?? defaults.containerCommand
    }
}

struct CommandLineOptions {
    let dryRun: Bool
    let printDefaultConfig: Bool
    let folderPath: String?

    init(arguments: [String]) {
        var dryRun = false
        var printDefaultConfig = false
        var folderPath: String?
        var index = 1

        while index < arguments.count {
            switch arguments[index] {
            case "--dry-run":
                dryRun = true
            case "--print-default-config":
                printDefaultConfig = true
            case "--folder":
                if index + 1 < arguments.count {
                    folderPath = arguments[index + 1]
                    index += 1
                }
            default:
                break
            }
            index += 1
        }

        self.dryRun = dryRun
        self.printDefaultConfig = printDefaultConfig
        self.folderPath = folderPath
    }
}

enum RunnerError: LocalizedError {
    case dockerNotFound
    case dockerFailed(status: Int32, output: String)
    case invalidFolder(String)

    var errorDescription: String? {
        switch self {
        case .dockerNotFound:
            return "Docker was not found. Install Docker Desktop, or set DOCKER_PATH to the docker executable."
        case .dockerFailed(let status, let output):
            return "Docker exited with status \(status).\n\n\(output)"
        case .invalidFolder(let path):
            return "The selected folder does not exist or is not a directory:\n\(path)"
        }
    }
}

@MainActor
final class DockerFolderRunnerApp: NSObject, NSApplicationDelegate {
    private let config: EffectiveConfig

    init(config: EffectiveConfig) {
        self.config = config
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        guard let folderURL = selectFolder() else {
            NSApp.terminate(nil)
            return
        }

        runDocker(for: folderURL)
    }

    private func selectFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder to mount into Docker"
        panel.prompt = "Run Container"
        panel.message = "The selected folder will be mounted at \(config.mountPath)."
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true

        return panel.runModal() == .OK ? panel.url : nil
    }

    private func runDocker(for folderURL: URL) {
        let config = self.config

        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                try DockerRunner(config: config).run(folderURL: folderURL)
            }

            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }

                switch result {
                case .success(let output):
                    self.showAlert(title: "Container finished", message: output.trimmedForAlert())
                case .failure(let error):
                    self.showAlert(title: "Container failed", message: error.localizedDescription.trimmedForAlert())
                }
                NSApp.terminate(nil)
            }
        }
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message.isEmpty ? "No output was produced." : message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

struct DockerRunner {
    let config: EffectiveConfig

    func run(folderURL: URL) throws -> String {
        guard folderURL.isDirectory else {
            throw RunnerError.invalidFolder(folderURL.path)
        }

        guard let dockerPath = findDockerExecutable() else {
            throw RunnerError.dockerNotFound
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: dockerPath)
        process.arguments = makeDockerArguments(folderURL: folderURL)

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        try process.run()
        process.waitUntilExit()

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8) ?? ""

        guard process.terminationStatus == 0 else {
            throw RunnerError.dockerFailed(status: process.terminationStatus, output: output)
        }

        return output
    }

    func makeDockerArguments(folderURL: URL) -> [String] {
        [
            "run",
            "--rm"
        ] +
        config.dockerArguments +
        [
            "-v",
            "\(folderURL.path):\(config.mountPath)",
            config.image
        ] +
        config.containerCommand
    }

    func commandPreview(folderURL: URL) -> String {
        let docker = findDockerExecutable() ?? "docker"
        return ([docker] + makeDockerArguments(folderURL: folderURL))
            .map { $0.shellEscaped }
            .joined(separator: " ")
    }

    private func findDockerExecutable() -> String? {
        let environment = ProcessInfo.processInfo.environment
        let explicitPath = environment["DOCKER_PATH"]

        let pathEntries = (environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        let pathCandidates = pathEntries.map { URL(fileURLWithPath: $0).appendingPathComponent("docker").path }

        let candidates = ([explicitPath].compactMap { $0 }) + [
            "/usr/local/bin/docker",
            "/opt/homebrew/bin/docker",
            "/Applications/Docker.app/Contents/Resources/bin/docker",
            "/usr/bin/docker"
        ] + pathCandidates

        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

func loadConfig() -> EffectiveConfig {
    let environment = ProcessInfo.processInfo.environment
    let executableDirectory = CommandLine.arguments.first
        .map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
    let explicitConfig = environment["DOCKER_FOLDER_RUNNER_CONFIG"].map(URL.init(fileURLWithPath:))
    let localConfig = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("docker-runner.json")
    let bundledConfig = executableDirectory?.appendingPathComponent("docker-runner.json")

    for url in [explicitConfig, localConfig, bundledConfig].compactMap({ $0 }) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            continue
        }

        do {
            let data = try Data(contentsOf: url)
            let overrides = try JSONDecoder().decode(RunnerConfig.self, from: data)
            return EffectiveConfig(overrides: overrides)
        } catch {
            fputs("Ignoring invalid config at \(url.path): \(error)\n", stderr)
        }
    }

    return .default
}

func printDefaultConfig() {
    print(
        """
        {
          "image": "alpine:latest",
          "mountPath": "/workspace",
          "dockerArguments": [],
          "containerCommand": [
            "sh",
            "-c",
            "echo 'Mounted folder:'; ls -la /workspace; echo; echo 'Container finished.'"
          ]
        }
        """
    )
}

let options = CommandLineOptions(arguments: CommandLine.arguments)
let config = loadConfig()

if options.printDefaultConfig {
    printDefaultConfig()
    exit(EXIT_SUCCESS)
}

if options.dryRun {
    let folderPath = options.folderPath ?? FileManager.default.currentDirectoryPath
    let folderURL = URL(fileURLWithPath: folderPath)

    guard folderURL.isDirectory else {
        fputs("\(RunnerError.invalidFolder(folderPath).localizedDescription)\n", stderr)
        exit(EXIT_FAILURE)
    }

    print(DockerRunner(config: config).commandPreview(folderURL: folderURL))
    exit(EXIT_SUCCESS)
}

let app = NSApplication.shared
let delegate = DockerFolderRunnerApp(config: config)
app.delegate = delegate
app.run()

extension URL {
    var isDirectory: Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            return false
        }
        return isDirectory.boolValue
    }
}

extension String {
    var shellEscaped: String {
        if isEmpty {
            return "''"
        }

        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-:@"))
        if unicodeScalars.allSatisfy({ allowed.contains($0) }) {
            return self
        }

        return "'" + replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    func trimmedForAlert(limit: Int = 6000) -> String {
        guard count > limit else {
            return self
        }

        let endIndex = index(startIndex, offsetBy: limit)
        return String(self[..<endIndex]) + "\n\n... output truncated ..."
    }
}
