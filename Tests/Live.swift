import Foundation
@main struct Live {
 static func main() async {
    let service = ForecastService()
    for top in [true,false] {
        let id=CommandLine.arguments.dropFirst().first ?? "hunter"
        guard let r=Resort.catalog.first(where:{$0.id==id}) else { exit(2) }
        print(OpenMeteo.modelURL(r,top))
        do {
            let f = try await service.fetch(r, top:top,withModels:true)
            guard let models=f.pairedModels(at:Date()) else {exit(4)}
            let daily=f.days(Date()).map {models.totals[$0.start]?.count ?? 0}
            print("Complete models by local day",daily)
            guard daily.contains(3) else {exit(3)}
            print("Forecast",f.resort.name,top ? "summit":"base",f.hours.count,"hours",f.next(Date(),24).percent,"coverage",f.fetched)
            guard f.next(Date(),24).centimeters != nil, f.days(Date()).last?.centimeters != nil else { exit(2) }
        } catch { print(error); exit(1) }
    }
 }
}
