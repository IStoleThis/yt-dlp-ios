import Foundation

/// Requests the maintained yt-dlp EJS solver to transform YouTube signature
/// and throttling challenges. The solver scripts are version-pinned so the
/// app never silently executes an arbitrary "latest" script.
@MainActor
final class YouTubeEJSChallengeSolver {
    static let ejsVersion = "0.9.0"

    struct Request: Encodable {
        let type: String
        let challenges: [String]
    }

    struct Output: Decodable {
        struct Response: Decodable {
            let type: String
            let data: [String: String]?
            let error: String?
        }
        let type: String
        let responses: [Response]?
        let error: String?
    }

    /// Solved values, keyed by the challenge they answer.
    struct Solutions {
        var n: [String: String] = [:]
        var signatures: [String: String] = [:]
    }

    private let runtime: YouTubeJavaScriptRuntime

    init(runtime: YouTubeJavaScriptRuntime? = nil) {
        self.runtime = runtime ?? YouTubeJavaScriptRuntime()
    }

    /// Solves both challenge families in one EJS invocation, grouped against
    /// the exact YouTube player script that produced the challenges.
    func solve(
        playerURL: URL,
        nChallenges: [String],
        signatureChallenges: [String]
    ) async throws -> Solutions {
        guard !nChallenges.isEmpty || !signatureChallenges.isEmpty else {
            return Solutions()
        }

        async let playerTask = fetchText(playerURL)
        async let libraryTask = fetchText(scriptURL("yt.solver.lib.min.js"))
        async let coreTask = fetchText(scriptURL("yt.solver.core.min.js"))

        let (player, library, core) = try await (playerTask, libraryTask, coreTask)
        let requests = [
            Request(type: "n", challenges: nChallenges),
            Request(type: "sig", challenges: signatureChallenges)
        ].filter { !$0.challenges.isEmpty }

        let input: [String: Any] = [
            "type": "player",
            "player": player,
            "requests": try requests.map {
                try JSONSerialization.jsonObject(with: JSONEncoder().encode($0))
            },
            "output_preprocessed": false
        ]
        let inputData = try JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])
        guard let inputJSON = String(data: inputData, encoding: .utf8) else {
            throw SolverError.invalidResponse
        }

        let program = """
        function require(name) {
          const value = (lib?.lib ?? lib)?.[name];
          if (!value) throw new Error("Missing EJS library: " + name);
          return value;
        }
        if (typeof structuredClone !== "function") {
          function structuredClone(value) { return JSON.parse(JSON.stringify(value)); }
        }
        \(library)
        \(core)
        JSON.stringify(jsc.default(\(inputJSON)));
        """

        let result = try await runtime.execute(program)
        guard let json = result.value as? String,
              let data = json.data(using: .utf8) else {
            throw SolverError.invalidResponse
        }
        let output = try JSONDecoder().decode(Output.self, from: data)
        guard output.type == "result" else {
            throw SolverError.challengeFailed(output.error ?? "EJS returned an unknown error.")
        }
        guard let responses = output.responses, responses.count == requests.count else {
            throw SolverError.invalidResponse
        }

        // EJS answers in request order and labels every success "result", so only
        // the request says whether an answer is for `n` or for a signature.
        var solutions = Solutions()
        for (request, response) in zip(requests, responses) {
            guard let data = response.data else {
                throw SolverError.challengeFailed(response.error ?? "The EJS challenge could not be solved.")
            }
            if request.type == "n" {
                solutions.n = data
            } else {
                solutions.signatures = data
            }
        }
        return solutions
    }

    private func scriptURL(_ filename: String) -> URL {
        URL(string: "https://github.com/yt-dlp/ejs/releases/download/\(Self.ejsVersion)/\(filename)")!
    }

    private func fetchText(_ url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.setValue("yt-dlp-iOS/0.2.0", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let text = String(data: data, encoding: .utf8) else {
            throw SolverError.resourceUnavailable(url.lastPathComponent)
        }
        return text
    }

    enum SolverError: LocalizedError {
        case resourceUnavailable(String)
        case invalidResponse
        case challengeFailed(String)

        var errorDescription: String? {
            switch self {
            case .resourceUnavailable(let name):
                return "Could not load the maintained YouTube challenge component: \(name). Check your internet connection and try again."
            case .invalidResponse:
                return "The YouTube challenge solver returned an invalid response."
            case .challengeFailed(let reason):
                return "YouTube challenge solving failed: \(reason)"
            }
        }
    }
}
