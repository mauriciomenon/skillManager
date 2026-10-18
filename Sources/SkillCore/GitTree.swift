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
        return hex(raw)
    }

    private static func sha1(_ kind: String, _ body: Data) -> Data {
        var h = Insecure.SHA1()
        h.update(data: Data("\(kind) \(body.count)\u{0}".utf8))
        h.update(data: body)
        return Data(h.finalize())
    }

    /// SHA-1 de blob lendo em blocos de 1 MiB; falha se o numero de bytes lidos != `size` (arquivo cresceu/encolheu durante a leitura).
    private static func blobFile(_ url: URL, size: Int) throws -> Data {
        guard let fh = try? FileHandle(forReadingFrom: url) else { throw HashError.unreadable(url.path) }
        defer { try? fh.close() }
        var h = Insecure.SHA1()
        h.update(data: Data("blob \(size)\u{0}".utf8))
        var read = 0
        while true {
            let next: Data?
            do { next = try fh.read(upToCount: 1 << 20) } catch { throw HashError.unreadable(url.path) }
            guard let chunk = next, !chunk.isEmpty else { break }   // nil/vazio = fim do arquivo (NAO e erro)
            read += chunk.count
            guard read <= size else { throw HashError.unreadable(url.path + " (mudou durante a leitura)") }
            h.update(data: chunk)
        }
        guard read == size else { throw HashError.unreadable(url.path + " (mudou durante a leitura)") }
        return Data(h.finalize())
    }

    private static func tree(_ dir: URL, _ budget: inout Int) throws -> Data? {
        let fm = FileManager.default
        let names: [String]
        do { names = try fm.contentsOfDirectory(atPath: dir.path) } catch { throw HashError.unreadable(dir.path) }
        var entries: [Entry] = []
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
                // Falha ao ler o destino NAO vira blob vazio (hash valido e falso): erro.
                guard let target = try? fm.destinationOfSymbolicLink(atPath: url.path) else { throw HashError.unreadable(url.path) }
                mode = "120000"; sha = sha1("blob", Data(target.utf8))
            case .typeRegular:
                // Leitura em blocos com o orcamento aplicado ANTES de ler tudo (arquivo de GBs nunca entra em memoria); o tamanho
                // do cabecalho do blob vem do stat e e CONFERIDO contra os bytes lidos (arquivo que mudou no meio => erro).
                let size = (attrs[.size] as? NSNumber)?.intValue ?? -1
                guard size >= 0 else { throw HashError.unreadable(url.path) }
                budget -= size
                guard budget >= 0 else { throw HashError.tooLarge }
                sha = try blobFile(url, size: size)
                // O Git so olha o bit executavel do DONO (0o100), nao qualquer bit x.
                let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0o644
                mode = perms & 0o100 != 0 ? "100755" : "100644"
            default:
                continue  // sockets/devices: o Git nao rastreia
            }
            entries.append(Entry(name: name, isDir: type == .typeDirectory, mode: mode, sha: sha))
        }
        return treeObject(entries)
    }

    /// Uma entrada de arvore do Git (`sha` = 20 bytes brutos).
    struct Entry { let name: String; let isDir: Bool; let mode: String; let sha: Data }

    /// SHA-1 do objeto tree (nil = sem entradas: o Git nao guarda pasta vazia). Usado pelo disco e pela `LockHashProof`.
    static func treeObject(_ entries: [Entry]) -> Data? {
        guard !entries.isEmpty else { return nil }
        func key(_ e: Entry) -> [UInt8] { Array(e.name.utf8) + (e.isDir ? [UInt8(ascii: "/")] : []) }   // regra de ordenacao do Git
        let body = entries.sorted { key($0).lexicographicallyPrecedes(key($1)) }
            .reduce(into: Data()) { $0.append(Data("\($1.mode) \($1.name)\u{0}".utf8) + $1.sha) }
        return sha1("tree", body)
    }

    static func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }
}
