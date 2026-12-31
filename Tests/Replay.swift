import Foundation

// Offline walk-forward evaluation. Input rows contain station, lead (days),
// reporting end (Unix seconds), local date, observed cm and model totals in cm.
@main struct Replay {
    struct Row: Decodable {
        let station,date:String
        let lead:Int
        let end,observed:Double
        let inputs:[String:Double]
    }
    static func main() throws {
        let raw=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
        let rows=try JSONDecoder().decode([Row].self,from:raw)
        print("station,date,lead_days,observed_in,best_match_in,equal_in,smart_in,training_days,models")
        for station in Set(rows.map(\.station)).sorted() {
            let sorted=rows.filter{$0.station==station}.sorted{$0.end<$1.end}
            for lead in SmartTrial.leads {
                var history=[SmartTrial]()
                var actual=[Date:Double]()
                for row in sorted where row.lead==lead {
                    let end=Date(timeIntervalSince1970:row.end)
                    // The earliest hourly prediction in a 24h total is for the first hour.
                    let issued=end.addingTimeInterval(-Double(lead*24+23)*3600)
                    precondition(actual[end]==nil && row.observed>=0)
                    guard let trial=SmartTrial.predict(end:end,issued:issued,lead:lead,inputs:row.inputs,history:history,actual:actual) else {continue}
                    let inches=[row.observed,trial.baseline,trial.equal,trial.smart].map{String(format:"%.6f",$0/2.54)}
                    print(([station,row.date,String(lead)]+inches+[String(trial.samples),trial.inputs.keys.sorted().joined(separator:"+")]).joined(separator:","))
                    history.append(trial)
                    actual[end]=row.observed
                }
            }
        }
    }
}
