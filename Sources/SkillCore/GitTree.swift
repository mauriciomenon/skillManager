import CryptoKit
import Foundation

/// SHA-1 da *tree* do Git de uma pasta: o MESMO algoritmo do `skillFolderHash` do lock do `npx skills` (tree SHA do GitHub).
/// Serve para verificar se uma copia local reproduz o conteudo upstream (restauracao verificada) e para detectar copias
/// identicas. Resultado != lock NAO prova corrupcao: o instalador exclui arquivos e desreferencia links, entao divergir e
/// "nao verificado", nunca "ruim".
public enum GitTree {
    public enum HashError: Error { case tooLarge, unreadable(String) }

    /// nil = pasta vazia (o Git nao rastreia pastas vazias). Lanca em erro de leitura ou acima de `maxBytes` (nunca hash parcial).
    public static func sha(of dir: URL, maxBytes: Int = 64 << 20) throws -> String? {
        var budget = maxBytes
        guard let raw = try tree(dir, &budget) else { return nil }
        return raw.map { String(format: "%02x", $0) }.joined()
    }

    private static func sha1(_ kind: String, _ body: Data) -> Data {
        var h = Insecure.SHA1()
        h.update(data: Data("\(kind) \(body.count)\u{0}".utf8))
        h.update(data: body)
        return Data(h.finalize())
    }

    private static func tree(_ dir: URL, _ budget: inout Int) throws -> Data? {
        let fm = FileManager.default
        let names: [String]
        do { names = try fm.contentsOfDirectory(atPath: dir.path) } catch { throw HashError.unreadable(dir.path) }
        var entries: [(sortKey: [UInt8], bytes: Data)] = []
        for name in names where name != ".git" {
            let url = dir.appendingPathComponent(name)
            // attributesOfItem NAO segue symlink: o tipo e o do proprio item, como o Git ve.
            guard let attrs = try? fm.attributesOfItem(atPath: url.path), let type = attrs[.type] as? FileAttributeType
            else { throw HashError.unreadable(url.path) }
            let mode: String, sha: Data
            switch type {
            case .typeDirectory:
                guard let t = try tree(url, &budget) else { continue }   // pasta vazia: nao entra
                mode = "40000"; sha = t
            case .typeSymbolicLink:
                let target = (try? fm.destinationOfSymbolicLink(atPath: url.path)) ?? ""
                mode = "120000"; sha = sha1("blob", Data(target.utf8))
            case .typeRegular:
                let size = (attrs[.size] as? Int) ?? 0
                budget -= size
                guard budget >= 0 else { throw HashError.tooLarge }
                guard let data = try? Data(contentsOf: url) else { throw HashError.unreadable(url.path) }
                let perms = (attrs[.posixPermissions] as? Int) ?? 0o644
                mode = perms & 0o111 != 0 ? "100755" : "100644"; sha = sha1("blob", data)
            default:
                continue  // sockets/devices: o Git nao rastreia
            }
            var key = Array(name.utf8); if type == .typeDirectory { key.append(UInt8(ascii: "/")) }   // regra de ordenacao do Git
            entries.append((key, Data("\(mode) \(name)\u{0}".utf8) + sha))
        }
        guard !entries.isEmpty else { return nil }
        entries.sort { $0.sortKey.lexicographicallyPrecedes($1.sortKey) }
        return sha1("tree", entries.reduce(into: Data()) { $0.append($1.bytes) })
    }
}
