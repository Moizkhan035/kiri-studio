import Foundation

struct HealthStatus: Decodable {
    let status: String
    let gpu_workers_online: Int
    let execution_mode: String
}

private struct CreateScanPayload: Encodable {
    let title: String
    let description: String
    let mode: String
    let input_type: String
}

private struct CreateScanResponse: Decodable {
    struct ScanRef: Decodable {
        let id: String
    }
    let scan: ScanRef
}

final class KiriAPIClient {
    private let baseURL: URL

    init?(serverURLString: String) {
        let trimmed = serverURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed) else { return nil }
        self.baseURL = url
    }

    func checkHealth() async throws -> HealthStatus {
        let url = baseURL.appendingPathComponent("api/health")
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(HealthStatus.self, from: data)
    }

    func uploadLiDARScan(title: String, description: String, fileURL: URL) async throws -> String {
        // 1. Create scan record on FastAPI backend
        var createReq = URLRequest(url: baseURL.appendingPathComponent("api/scans"))
        createReq.httpMethod = "POST"
        createReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        createReq.httpBody = try JSONEncoder().encode(
            CreateScanPayload(
                title: title,
                description: description,
                mode: "lidar",
                input_type: "model"
            )
        )

        let (createData, createResp) = try await URLSession.shared.data(for: createReq)
        guard let http1 = createResp as? HTTPURLResponse, (200...299).contains(http1.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let scanId = try JSONDecoder().decode(CreateScanResponse.self, from: createData).scan.id

        // 2. Upload exported .OBJ / .USDZ file via multipart/form-data
        let boundary = "Boundary-\(UUID().uuidString)"
        var uploadReq = URLRequest(url: baseURL.appendingPathComponent("api/scans/\(scanId)/upload"))
        uploadReq.httpMethod = "POST"
        uploadReq.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let fileData = try Data(contentsOf: fileURL)
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"files\"; filename=\"\(fileURL.lastPathComponent)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        uploadReq.httpBody = body

        let (_, uploadResp) = try await URLSession.shared.data(for: uploadReq)
        guard let http2 = uploadResp as? HTTPURLResponse, (200...299).contains(http2.statusCode) else {
            throw URLError(.cannotWriteToFile)
        }
        return scanId
    }
}
