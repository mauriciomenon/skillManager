import Charts
import SwiftUI
import SkillCore

/// Graficos de evolucao (pedido: "graficos de alteracoes quantidades"): um ponto por dia, do ultimo scan do dia.
struct StatsChartView: View {
    @Bindable var model: Model
    @Environment(\.skin) private var skin

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if model.stats.isEmpty {
                    ContentUnavailableView("Sem histórico ainda", systemImage: "chart.xyaxis.line", description: Text("Cada scan grava um ponto; o gráfico aparece a partir do primeiro."))
                } else {
                    chart("Skills", [("Total", \.total, skin.accent), ("Com problema", \.bad, skin.warn), ("Atalhos quebrados", \.broken, skin.bad)])
                    chart("Peso no contexto (tokens estimados de nome + descrição, somados)", [("Tokens", \.tokens, skin.accent)])
                    if let last = model.stats.last, let first = model.stats.first, model.stats.count > 1 {
                        Text("De \(first.day) a \(last.day): total \(signed(last.total - first.total)), com problema \(signed(last.bad - first.bad)), quebrados \(signed(last.broken - first.broken)), tokens \(signed(last.tokens - first.tokens)).")
                            .font(.callout).foregroundStyle(skin.muted)
                    }
                }
            }.padding(16)
        }
        .task { await model.loadStats() }
    }

    private func signed(_ n: Int) -> String { n > 0 ? "+\(n)" : "\(n)" }

    private func chart(_ title: String, _ series: [(String, KeyPath<StatPoint, Int>, Color)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Chart {
                ForEach(series, id: \.0) { s in
                    ForEach(model.stats) { p in
                        LineMark(x: .value("Dia", p.date, unit: .day), y: .value(s.0, p[keyPath: s.1]))
                            .foregroundStyle(by: .value("Série", s.0))
                        PointMark(x: .value("Dia", p.date, unit: .day), y: .value(s.0, p[keyPath: s.1]))
                            .foregroundStyle(by: .value("Série", s.0)).symbolSize(20)
                    }
                }
            }
            .chartForegroundStyleScale(domain: series.map(\.0), range: series.map(\.2))
            .frame(height: 220)
        }
    }
}
