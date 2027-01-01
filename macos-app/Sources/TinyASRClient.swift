import Foundation

final class TinyASRClient {
    private var process: Process?
    private var stdinHandle: FileHandle?
    private var stdoutHandle: FileHandle?
    private var stderrHandle: FileHandle?

    private let writeQueue = DispatchQueue(label: "com.tasr.helper.stdin")
    private var readBuffer = Data()
    private var isStoppingIntentionally = false

    var onEvent: ((HelperEvent) -> Void)?
    var onTermination: ((Int32) -> Void)?

    func locateBackend() -> (python: URL, script: URL)? {
        let fm = FileManager.default

        // 1. Inside app bundle: Contents/Resources/backend
        if let resURL = Bundle.main.resourceURL {
            let py = resURL.appendingPathComponent("backend/.venv/bin/python")
            let sc = resURL.appendingPathComponent("backend/stt_helper.py")
            if fm.isExecutableFile(atPath: py.path), fm.fileExists(atPath: sc.path) {
                return (py, sc)
            }
        }

        // 2. Installed via DMG / curl / Homebrew: ~/Library/Application Support/Mimiky/backend
        if let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let base = appSupport.appendingPathComponent("Mimiky/backend")
            let py = base.appendingPathComponent(".venv/bin/python")
            let sc = base.appendingPathComponent("stt_helper.py")
            if fm.isExecutableFile(atPath: py.path), fm.fileExists(atPath: sc.path) {
                return (py, sc)
            }
        }

        // 3. Sibling of .app bundle (repo root for local development)
        let bundleParent = Bundle.main.bundleURL.deletingLastPathComponent()
        let siblingCandidates = [
            bundleParent,
            bundleParent.deletingLastPathComponent(),
            URL(fileURLWithPath: fm.currentDirectoryPath),
        ]
        for base in siblingCandidates {
            let py = base.appendingPathComponent("backend/.venv/bin/python")
            let sc = base.appendingPathComponent("stt_helper.py")
            if fm.isExecutableFile(atPath: py.path), fm.fileExists(atPath: sc.path) {
                return (py, sc)
            }
        }

        return nil
    }

    func start(initialModel: String, threads: Int = 2) throws {
        stop()
        isStoppingIntentionally = false

        guard let backend = locateBackend() else {
            throw NSError(
                domain: "TASR.TinyASRClient",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Could not find backend/.venv/bin/python and backend/stt_helper.py"]
            )
        }

        let proc = Process()
        proc.executableURL = backend.python
        proc.arguments = [backend.script.path, initialModel, String(threads)]

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardInput = stdinPipe
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        stdinHandle = stdinPipe.fileHandleForWriting
        stdoutHandle = stdoutPipe.fileHandleForReading
        stderrHandle = stderrPipe.fileHandleForReading

        readBuffer.removeAll(keepingCapacity: true)

        stdoutHandle?.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self?.handleStdout(data)
        }

        stderrHandle?.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let msg = String(data: data, encoding: .utf8) else {
                handle.readabilityHandler = nil
                return
            }
            NSLog("TASR-helper stderr: \(msg)")
        }

        proc.terminationHandler = { [weak self] p in
            guard let self else { return }
            self.stdoutHandle?.readabilityHandler = nil
            self.stderrHandle?.readabilityHandler = nil
            if !self.isStoppingIntentionally {
                DispatchQueue.main.async {
                    self.onTermination?(p.terminationStatus)
                }
            }
        }

        try proc.run()
        self.process = proc
    }

    func stop() {
        isStoppingIntentionally = true
        if process?.isRunning == true {
            send(["cmd": "quit"])
            usleep(50_000)
            process?.terminate()
        }
        stdoutHandle?.readabilityHandler = nil
        stderrHandle?.readabilityHandler = nil
        stdinHandle = nil
        stdoutHandle = nil
        stderrHandle = nil
        process = nil
    }

    func loadModel(_ modelId: String) {
        send(["cmd": "load", "model": modelId])
    }

    func listModels() {
        send(["cmd": "list_models"])
    }

    func downloadModel(_ modelId: String) {
        send(["cmd": "download", "model": modelId])
    }

    func startStream(language: String, translateTo: String? = nil) {
        var payload: [String: Any] = ["cmd": "start", "language": language]
        if let translateTo, !translateTo.isEmpty {
            payload["translate_to"] = translateTo
        }
        send(payload)
    }

    func sendAudio(_ pcmData: Data) {
        send(["cmd": "audio", "pcm": pcmData.base64EncodedString()])
    }

    func stopStream() {
        send(["cmd": "stop"])
    }

    func cancelStream() {
        send(["cmd": "cancel"])
    }

    private func send(_ dict: [String: Any]) {
        writeQueue.async { [weak self] in
            guard let handle = self?.stdinHandle else { return }
            guard let data = try? JSONSerialization.data(withJSONObject: dict) else { return }
            var line = data
            line.append(0x0A) // newline
            do {
                try handle.write(contentsOf: line)
            } catch {
                NSLog("TASR: Failed writing to helper stdin: \(error.localizedDescription)")
            }
        }
    }

    private func handleStdout(_ data: Data) {
        readBuffer.append(data)
        while let newlineIndex = readBuffer.firstIndex(of: 0x0A) {
            let lineData = readBuffer.subdata(in: readBuffer.startIndex..<newlineIndex)
            readBuffer.removeSubrange(readBuffer.startIndex...newlineIndex)
            guard !lineData.isEmpty else { continue }
            do {
                let event = try JSONDecoder().decode(HelperEvent.self, from: lineData)
                DispatchQueue.main.async { [weak self] in
                    self?.onEvent?(event)
                }
            } catch {
                if let raw = String(data: lineData, encoding: .utf8) {
                    NSLog("TASR: Failed to decode helper line: \(raw) (\(error))")
                }
            }
        }
    }
}
