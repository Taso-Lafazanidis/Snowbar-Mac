import SwiftUI

struct Weather:View {
    let f:Forecast
    let now:Date
    let u:Units
    let ink:Ink
    @Binding var expanded:Bool
    @State private var selectedDay:Date?
    #if DEBUG
    @State private var details=CommandLine.arguments.contains("--history")
    #else
    @State private var details=false
    #endif
    var body:some View {
        let hour = f.current(now)
        let next = f.next(now,24)
        let days = f.days(now)
        let maxSnow = max(1,days.compactMap(\.centimeters).max() ?? 1)
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Label((f.top ? "Summit":"Base")+" forecast",systemImage:"snowflake").foregroundStyle(ink.accent).fontWeight(.semibold)
                Spacer()
                Text(hour?.end.local("MMM d · h a z",f.resort) ?? "No current hour").foregroundStyle(ink.muted).font(.caption)
            }
            HStack(alignment:.top,spacing:12) {
                VStack(alignment:.leading,spacing:2) {
                    Text(u.snow(next.centimeters)).font(.system(size:28,weight:.semibold,design:.rounded)).lineLimit(1).minimumScaleFactor(0.65)
                    Text("Snow · next 24h").foregroundStyle(ink.muted).font(.caption)
                }.frame(maxWidth:.infinity,alignment:.leading)
                VStack(alignment:.leading,spacing:2) {
                    Text(u.temp(hour?.temp)+(hour?.temp == nil ? "":u.metric ? "C":"F")).font(.system(size:24,weight:.semibold))
                    Text("Feels "+u.temp(hour?.feels)).font(.caption).foregroundStyle(ink.muted)
                }
                VStack(alignment:.leading,spacing:4) {
                    Label(u.speed(hour?.wind),systemImage:"wind").fontWeight(.medium)
                    Text("Gust "+u.speed(hour?.gust)).font(.caption).foregroundStyle(ink.muted)
                }.padding(.top,3)
            }
            Divider()
            HStack(spacing:4) {
                amount("Night",f.night(now))
                amount("48h",f.next(now,48))
                amount("72h",f.next(now,72))
            }
        }.monospacedDigit().padding(12).snowCard(ink,radius:11)
        Text(f.summary(now,u)).foregroundStyle(ink.muted).font(.system(size:12)).fixedSize(horizontal:false,vertical:true)
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text(expanded ? "7-day forecast":"5-day forecast").fontWeight(.semibold)
                Text("· "+u.snowUnit).foregroundStyle(ink.muted)
                Spacer()
                Button(expanded ? "Collapse":"7 days & hourly") { expanded.toggle() }.buttonStyle(.plain).foregroundStyle(ink.accent)
            }
            let visible=Array(days.prefix(expanded ? 7:5))
            let focus=visible.first(where:{$0.start==selectedDay}) ?? visible.first
            HStack(alignment:.bottom,spacing:3) {
                ForEach(visible,id:\.start) { day in
                    Button {
                        selectedDay=day.start
                    } label: {
                        dayBar(day,maxSnow).padding(.vertical,5)
                            .background(day.start==focus?.start ? ink.accent.opacity(0.14):Color.clear,in:RoundedRectangle(cornerRadius:7))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(day.start==focus?.start ? .isSelected:[])
                }
            }
            if let focus {
                Divider()
                outlook(focus,lead:visible.firstIndex(where:{$0.start==focus.start}) ?? 0)
            }
        }.padding(12).snowCard(ink,radius:11)
        if expanded { hourly }
    }
    func dayBar(_ day:Window, _ maxSnow:Double) -> some View {
        let cm = day.centimeters
        let label = day.start.local("EEE d",f.resort)
        let height: CGFloat = (cm ?? 0) <= 0 ? 0 : max(2,24 * (cm ?? 0)/maxSnow)
        let description = [label,"snow "+u.snow(cm),"high "+u.temp(day.high),"low "+u.temp(day.low),"coverage "+day.percent].joined(separator:", ")
        return VStack(spacing:5) {
            Text(label).foregroundStyle(ink.muted)
            Text(u.amount(cm)).fontWeight(.medium)
            ZStack(alignment:.bottom) {
                RoundedRectangle(cornerRadius:3).fill(ink.muted.opacity(0.12)).frame(height:24)
                RoundedRectangle(cornerRadius:3).fill(ink.control).frame(height:height)
            }.frame(width:18)
            Text(u.temp(day.high)+"/"+u.temp(day.low)).foregroundStyle(ink.muted)
        }.font(.system(size:11,weight:.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
        .frame(maxWidth:.infinity).accessibilityElement(children:.ignore)
        .accessibilityLabel(description).help("Calendar day · snow coverage "+day.percent)
    }
    func amount(_ label:String,_ w:Window) -> some View {
        HStack(spacing:4) {
            Text(label).foregroundStyle(ink.muted)
            Text(u.snow(w.centimeters)).fontWeight(.medium)
        }.font(.system(size:12)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth:.infinity)
        .help(w.start.local("EEE h:mm a",f.resort)+" – "+w.end.local("EEE h:mm a",f.resort)+" · "+w.percent+" coverage")
    }
    var hourly:some View {
        VStack(alignment:.leading,spacing:9) {
            Text("Hourly outlook").fontWeight(.semibold)
            Text("Resort time · snow and rain for the hour ending at each timestamp. The first interval may have started.").foregroundStyle(ink.muted).font(.caption)
            ScrollView(.horizontal,showsIndicators:true) {
                LazyHStack(spacing:8) {
                    ForEach(Array(f.hours.filter{$0.end > now}.prefix(168))) { h in
                        VStack(alignment:.leading,spacing:6) {
                            Text(h.end.local("EEE h a z",f.resort)).fontWeight(.semibold)
                            Text(u.temp(h.temp) + ((h.temp ?? 1) <= 0 ? " · ≤ freezing":""))
                            Text("Snow  "+u.snow(h.snow))
                            Text("Rain  "+(h.rain.map { u.metric ? String(format:"%.1f mm",$0):String(format:"%.2f in",$0/25.4) } ?? "—"))
                            Text("Wind  "+u.speed(h.wind))
                            Text("Gust  "+u.speed(h.gust))
                        }.padding(10).font(.caption).monospacedDigit().snowCard(ink,radius:9)
                    }
                }.padding(.bottom,9)
            }.frame(height:151)
        }
    }
}

extension Weather {
    private func forecastValue(_ title:String,_ cm:Double?) -> some View {
        VStack(alignment:.leading,spacing:3) {
            Text(title).foregroundStyle(ink.muted)
            Text(u.snow(cm)).font(.system(size:15,weight:.semibold,design:.rounded))
        }.padding(8).frame(maxWidth:.infinity,alignment:.leading)
            .background(ink.muted.opacity(0.09),in:RoundedRectangle(cornerRadius:7))
    }

    @ViewBuilder
    private func outlook(_ day:Window,lead:Int) -> some View {
        let models=f.pairedModels(at:now)
        let values=models?.totals[day.start] ?? [:]
        let estimates=SnowModels.names.compactMap{values[$0]}
        let confidence=SnowModels.confidence(estimates,best:day.centimeters,lead:lead)
        let readings=(f.history ?? []).filter { $0.totals[day.start] != nil }
        let label=day.start.local("EEE d",f.resort)
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Text(label).fontWeight(.semibold)
                if let low=estimates.min(),let high=estimates.max(), estimates.count>=2 {
                    Text(u.amount(low)==u.amount(high) ? u.snow(high):u.amount(low)+"–"+u.snow(high))
                    Spacer()
                    Text(confidence=="Unavailable" ? "No confidence rating":confidence+" confidence").foregroundStyle(confidence=="Low" ? ink.caution:ink.accent)
                } else {
                    Spacer()
                    Text("Model range unavailable").foregroundStyle(ink.muted)
                }
            }.lineLimit(1).minimumScaleFactor(0.8)
            if let avg=SnowModels.mean(estimates) {
                HStack(spacing:8) {
                    forecastValue("Best Match",day.centimeters)
                    forecastValue("\(estimates.count)-model average",avg)
                }
                if SnowModels.disagreement(estimates,best:day.centimeters) {
                    Text("Best Match differs from the model average.").foregroundStyle(ink.caution)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
            Button { details.toggle() } label: {
                HStack {
                    Image(systemName:"clock.arrow.circlepath")
                    Text("Models & forecast history")
                    Spacer()
                    Image(systemName:details ? "chevron.up":"chevron.down")
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(ink.accent)
            if details {
                if let models {
                    HStack {
                        ForEach(SnowModels.names,id:\.self) { name in
                            VStack(spacing:3) {
                                Text(name).foregroundStyle(ink.muted)
                                Text(u.snow(values[name])).fontWeight(.semibold)
                            }.frame(maxWidth:.infinity).padding(.vertical,6)
                                .background(ink.muted.opacity(0.09),in:RoundedRectangle(cornerRadius:6))
                        }
                    }
                    Text("Fetched together · "+models.fetched.local("MMM d · h:mm a z",f.resort)).foregroundStyle(ink.muted)
                }
                Text("The chart uses Best Match. The average and range use complete model days. Confidence considers their spread, the gap from Best Match and time ahead.")
                    .foregroundStyle(ink.muted).fixedSize(horizontal:false,vertical:true)
                Divider()
                Text("Best Match history · "+label).fontWeight(.semibold)
                if readings.count<2 {
                    Text("Changes appear after another complete forecast for this day.").foregroundStyle(ink.muted).fixedSize(horizontal:false,vertical:true)
                } else {
                    let peak=max(0.01,readings.compactMap{$0.totals[day.start]}.max() ?? 0)
                    let prior=readings.dropLast().last(where: { $0.fetched <= f.fetched.addingTimeInterval(-86400) }) ?? readings[readings.count-2]
                    if let latest=day.centimeters,let old=prior.totals[day.start] {
                        let delta=latest-old
                        let change=abs(delta)<0.0001 ? "Unchanged":(delta>0 ? "Up ":"Down ")+u.snow(abs(delta))
                        Text(change+" since "+prior.fetched.local("MMM d, h:mm a",f.resort)).foregroundStyle(ink.accent)
                    }
                    ScrollView {
                        LazyVStack(spacing:6) {
                            ForEach(Array(readings.reversed()),id:\.fetched) { item in
                                let value=item.totals[day.start] ?? 0
                                HStack {
                                    Text(item.fetched.local("MMM d, h:mm a",f.resort)).foregroundStyle(ink.muted).frame(width:113,alignment:.leading)
                                    GeometryReader { geo in
                                        Capsule().fill(ink.control).frame(width:geo.size.width*value/peak)
                                    }.frame(height:5).background(ink.muted.opacity(0.1),in:Capsule())
                                    Text(u.snow(value)).frame(width:64,alignment:.trailing)
                                }
                            }
                        }.padding(.trailing,6)
                    }.frame(height:min(115,CGFloat(readings.count)*23)).id(day.start)
                    Text("Local forecast snapshots · resort time").foregroundStyle(ink.muted)
                }
            }
        }.font(.caption).monospacedDigit()
    }
}

struct AccuracyCard: View {
    let r:Resort
    let record:SnowVerification?
    let note:String?
    let u:Units
    let ink:Ink
    @State private var open=false
    @State private var source:Int?
    @State private var horizon=1
    @State private var snowy=false

    private func amount(_ cm:Double)->String {
        let value=u.metric ? cm:cm/2.54
        return value.formatted(.number.precision(.fractionLength(2)))+" "+u.snowUnit
    }

    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Button {open.toggle()} label:{
                HStack {
                    Label("Forecast accuracy",systemImage:"chart.bar.xaxis").fontWeight(.semibold)
                    Spacer()
                    if let record {
                        Text(record.station.canada ? "On mountain · approx.":"Nearby station").font(.caption).foregroundStyle(ink.muted)
                    }
                    Image(systemName:open ? "chevron.up":"chevron.down").foregroundStyle(ink.accent)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if open,let record { breakdown(record) }
            if let note {Text(note).font(.caption).foregroundStyle(ink.muted)}
            else if record==nil {Text("Waiting for measured snowfall reports.").font(.caption).foregroundStyle(ink.muted)}
        }.padding(12).snowCard(ink,radius:11)
    }

    private func breakdown(_ data:SnowVerification) -> some View {
        let s=data.station
        let distance=(u.metric ? s.km:s.km/1.609344).formatted(.number.precision(.fractionLength(1)))+(u.metric ? " km":" mi")
        let tab=source ?? (data.scores(live:true,snowOnly:false).days.isEmpty ? 0:1)
        let live=tab==1
        let scores=data.scores(live:live,snowOnly:snowy)
        let forecasts=live ? data.saved:data.archived
        return VStack(alignment:.leading,spacing:9) {
            Text(s.name+" · "+distance+" · "+u.elevation(s.meters)).fontWeight(.medium)
            Text(s.canada ? "Roundhouse daily snowfall. Local calendar days approximate the unknown cutoff.":"Measured snowfall at the station, ending at "+String(format:"%02d:00",s.hour)+" local time. Forecasts use its location and elevation.")
                .foregroundStyle(ink.muted)
            Picker("Score source",selection:Binding(get:{tab},set:{source=$0})) {
                Text("24h archive").tag(0)
                Text("Saved").tag(1)
                #if DEBUG
                Text("Smart").tag(2)
                #endif
            }.pickerStyle(.segmented).labelsHidden()
            Toggle("Snowy days only",isOn:$snowy).toggleStyle(.switch).controlSize(.mini)
            if tab==2 { smartPanel(data) } else {
            if let latest=scores.days.first {
                HStack {
                    Text("Avg. absolute error").fontWeight(.semibold)
                    Spacer()
                    Text(String(scores.days.count)+" matched days").foregroundStyle(ink.muted)
                }
                ForEach(scores.errors,id:\.name) { item in
                    HStack {
                        Text(item.name).frame(width:72,alignment:.leading)
                        GeometryReader { g in
                            Capsule().fill(ink.control).frame(width:g.size.width*item.cm/max(scores.errors.last?.cm ?? 0,0.001))
                        }.frame(height:6).background(ink.muted.opacity(0.13),in:Capsule())
                        Text(amount(item.cm)).frame(width:78,alignment:.trailing)
                    }
                }
                Text("Lower is better"+(scores.days.count<10 ? " · Small sample":"")+" · "+(scores.days.last ?? latest).local("MMM d",r)+" – "+latest.local("MMM d",r)).foregroundStyle(ink.muted)
                Divider()
                HStack {
                    Text("Latest measured · "+reportDate(latest,s)).fontWeight(.medium)
                    Spacer()
                    Text(amount(data.actual[latest] ?? 0)).foregroundStyle(ink.accent)
                }
                ForEach(scores.errors,id:\.name) { item in
                    if let value=forecasts[latest]?[item.name] {
                        HStack { Text(item.name); Spacer(); Text(amount(value)) }.foregroundStyle(ink.muted)
                    }
                }
            } else {
                Text(live ? "Waiting for matching observations. Snowbar saves all four models before each reporting period.":"No matching archive days for this filter.")
            }
            Text(live ? "All four models from the same forecast check. Only complete days count.":"Each hour was forecast 24 hours ahead. ECMWF is tracked in Saved forecasts because archive coverage is incomplete.")
                .foregroundStyle(ink.muted)
            }
            Text((s.canada ? "ECCC":"RCC-ACIS")+" · Open-Meteo · Checked "+data.checked.local("MMM d, h:mm a",r)).foregroundStyle(ink.muted)
        }.font(.caption).monospacedDigit().fixedSize(horizontal:false,vertical:true)
    }
    private func reportDate(_ end:Date,_ station:SnowStation)->String {
        end.addingTimeInterval(station.hour==24 ? -1:0).local("MMM d",r)
    }
}

extension AccuracyCard {
    private func smartPanel(_ data:SnowVerification) -> some View {
        let scores=data.smartScores(lead:horizon,snowOnly:snowy)
        let trials=(data.trials ?? []).filter{$0.lead==horizon}
        let last=trials.max{$0.end<$1.end}
        return VStack(alignment:.leading,spacing:9) {
            Picker("Days ahead",selection:$horizon) {
                ForEach(SmartTrial.leads,id:\.self) { lead in
                    Text(lead==1 ? "1 day":"\(lead) days").tag(lead)
                }
            }.pickerStyle(.segmented).labelsHidden()
            if let t=last {
                HStack {
                    Text("Latest prediction · "+reportDate(t.end,data.station)).fontWeight(.medium)
                    Spacer()
                    Text("Station").foregroundStyle(ink.muted)
                }
                HStack(spacing:5) {
                    column("Best Match",t.baseline)
                    column("Equal",t.equal)
                    column("Smart",t.smart)
                }
                Text(t.inputs.keys.sorted().joined(separator:" · ")).foregroundStyle(ink.muted)
                Text(t.samples==0 ? "Starting with equal weights until earlier reports arrive.":"Weighted using \(t.samples) earlier matched days at this lead.").foregroundStyle(ink.muted)
            } else { Text("Waiting for a complete forecast at this lead.") }
            Divider()
            if scores.days.isEmpty {
                Text("Waiting for matching measurements. Your main forecast stays on Best Match.").foregroundStyle(ink.muted)
            } else {
                Text("Average miss · \(scores.days.count) matched days").fontWeight(.semibold)
                ForEach(scores.errors,id:\.name) { item in
                    HStack {
                        Text(item.name).frame(width:72,alignment:.leading)
                        GeometryReader { g in
                            Capsule().fill(item.name=="Smart" ? ink.accent:ink.muted)
                                .frame(width:g.size.width*item.cm/max(scores.errors.map(\.cm).max() ?? 0,0.001))
                        }.frame(height:6).background(ink.muted.opacity(0.12),in:Capsule())
                        Text(amount(item.cm)).frame(width:78,alignment:.trailing)
                    }
                }
                Text("Lower is better. Only forecasts saved before snowfall count."+(scores.days.count<10 ? " Small sample.":"")).foregroundStyle(ink.muted)
            }
        }
    }

    private func column(_ title:String,_ cm:Double) -> some View {
        VStack(spacing:4) {
            Text(title).foregroundStyle(ink.muted)
            Text(amount(cm)).fontWeight(.semibold)
        }.frame(maxWidth:.infinity).padding(.vertical,8)
            .background((title=="Smart" ? ink.control:ink.muted).opacity(0.13),in:RoundedRectangle(cornerRadius:6))
    }
}
