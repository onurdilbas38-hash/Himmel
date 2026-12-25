// Prüft Rechenlogik und danach die echten Datenquellen. Läuft unter Linux, siehe 1-pruefen.yml.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
var fails = 0
func check(_ ok: Bool, _ name: String, _ info: Any = "") { if !ok { fails += 1; print("FEHLER:", name, info) } }
func near(_ a: Double, _ b: Double, _ tol: Double) -> Bool { abs(a-b) <= tol }
let iso = ISO8601DateFormatter()
func D(_ s: String) -> Date { iso.date(from: s)! }
let clock = Clock.berlin

@main struct T { static func main() async throws {
 // Projektion: Ecken laut Bright-Sky-Doku
 for (lat,lon,x,y) in [(55.86208711,1.463301510,-0.5,-0.5),(55.84543856,18.73161645,1099.5,-0.5),(45.68460578,16.58086935,1099.5,1199.5),(45.69642538,3.566994635,-0.5,1199.5)] {
  let p = RadarGrid.pixel(lat: lat, lon: lon); check(near(p.x,x,0.02)&&near(p.y,y,0.02),"Ecke",p) }
 let p = RadarGrid.pixel(lat: 51.1652, lon: 7.0671); check(near(p.x,328.122,0.01)&&near(p.y,575.351,0.01),"Solingen",p)
 // Astro Solingen 25.12.2026: Aufgang ~8:33, Untergang ~16:28
 let xmas = D("2026-12-25T13:00:00Z"); let P = Place.solingen
 let s = Astro.sun(on: xmas, lat: P.lat, lon: P.lon, clock: clock)!; print("Sonne", clock.time(s.rise), clock.time(s.set))
 let su = Astro.sun(on: D("2026-06-21T10:00:00Z"), lat: P.lat, lon: P.lon, clock: clock)!; print("Sommer", clock.time(su.rise), clock.time(su.set))
 let m = Astro.moon(on: xmas, lat: P.lat, lon: P.lon, clock: clock); print("Mond", m.name, m.phase, m.lit, m.rise.map(clock.time) as Any, m.set.map(clock.time) as Any)
 print("Vollmond", Astro.nextFullMoon(after: D("2026-12-01T00:00:00Z")), Astro.nextFullMoon(after: xmas))
 // Open-Meteo Parser
 let t0 = D("2026-12-24T23:00:00Z").timeIntervalSince1970
 func om(_ suffix: String, _ temp: (Int)->Double, _ rain: (Int)->Double, prob: Bool, days: Int = 11, start: Int = -24) -> Data {
  let idx = Array(start..<(days*24-24)); var h: [String: Any] = ["time": idx.map { t0 + Double($0)*3600 }]
  h["temperature_2m"+suffix] = idx.map(temp); h["relative_humidity_2m"+suffix] = idx.map { _ in 80 }
  h["dew_point_2m"+suffix] = idx.map { temp($0)-3 }; h["precipitation"+suffix] = idx.map { rain($0-1) }
  h["precipitation_probability"+suffix] = idx.map { prob ? (rain($0-1)>0 ? 80 : 5) as Any : NSNull() }
  h["weather_code"+suffix] = idx.map { rain($0)>0 ? 61 : 3 }; h["cloud_cover"+suffix] = idx.map { _ in 90 }
  h["wind_speed_10m"+suffix] = idx.map { _ in 10.5 }; h["wind_gusts_10m"+suffix] = idx.map { _ in 25 }; h["wind_direction_10m"+suffix] = idx.map { _ in 250 }
  let q = Array(0..<(48*4)); let fine: [String: Any] = ["time": q.map { t0 + Double($0)*900 }, "precipitation"+suffix: q.map { rain(Int(floor(Double($0-1)/4)))/4 }]
  return try! JSONSerialization.data(withJSONObject: ["timezone":"Europe/Berlin","hourly":h,"minutely_15":fine]) }
 let day: (Int)->Double = { 8 + 4*sin(Double($0-9)/24*2 * .pi) + ($0 < 0 ? 4 : 0) }
 let wet: (Int)->Double = { (17...19).contains($0) ? 1.0 : 0 }  // heute 17-20 Uhr
 let icon = try OpenMeteo.parse(om("", day, wet, prob: true), model: "x")
 let ec = try OpenMeteo.parse(om("_ecmwf_ifs", { day($0)+1 }, wet, prob: false), model: "ecmwf_ifs")
 let gfs = try OpenMeteo.parse(om("", { day($0)+($0>96 ? 8:0) }, { $0>96 ? 0.3 : wet($0) }, prob: false), model: "x")
 check(icon.hours.count == 264, "Stunden", icon.hours.count)
 check(icon.hours.first{ $0.time == D("2026-12-25T16:00:00Z") }!.rain == 1, "Regen verschoben auf Stundenbeginn")
 check(ec.hours.count == 264 && ec.hours[0].prob == nil, "Suffix/Null")
 check(icon.quarters.first{ $0.time == D("2026-12-25T16:00:00Z") }!.rain == 0.25 && icon.quarters.first{ $0.time == D("2026-12-25T15:45:00Z") }!.rain == 0, "Viertelstunden")
 let now = D("2026-12-25T13:35:00Z") // 14:35
 let models: [Source:[Hour]] = [.icon: icon.hours, .ecmwf: ec.hours, .gfs: gfs.hours]
 let meas = Measured(time: D("2026-12-25T13:30:00Z"), temp: 13, station: "Solingen-Hohenscheid", distance: 3337)
 let hrs = Blend.hours(models, measured: meas, now: now)
 check(near(Blend.temperature(hrs, at: now)!, 13, 0.5), "Messabgleich", Blend.temperature(hrs, at: now)!)
 let ds = Blend.days(hrs, models: models, clock: clock, now: now)
 for d in ds { print(clock.shortDate(d.date), Format.whole(d.low), Format.whole(d.high), Format.rain(d.rain), d.prob ?? -1, d.sky, d.confidence as Any, d.highSpread.map(Format.whole), "\(d.modelsWithRain)/\(d.modelCount)") }
 check(ds[1].confidence == .high && ds.last!.confidence == .low, "Sicherheit")
 // Bright Sky
 func radar(_ f: (Int)->Int, issued: String = "2026-12-25T13:30:00+00:00") -> Data {
  let fr = (0..<25).map { i -> [String:Any] in let v = f(i); let ti = iso.string(from: D("2026-12-25T12:30:00Z").addingTimeInterval(Double(i)*300))
   return ["timestamp": ti, "source": "RADARCOMP::RV::"+(i<=12 ? ti : issued), "precipitation_5": (0..<7).map { _ in (0..<7).map { _ in v } }] }
  return try! JSONSerialization.data(withJSONObject: ["radar": fr, "latlon_position": ["x":2.122,"y":2.351], "bbox":[1,2,3,4]]) }
 var data = WeatherData(place: P, timeZone: "Europe/Berlin"); data.hours = hrs; data.days = ds; data.quarters = icon.quarters; data.measured = meas; data.forecastTime = now
 func rain(_ f: (Int)->Int, _ label: String, at n: Date = now) throws { let r = try BrightSky.parseRadarPoint(radar(f)); data.radar = r.points; data.radarTime = r.issued
  check(r.issued == D("2026-12-25T13:30:00Z"), "Radarzeit", r.issued)
  let o = RainOutlook(data: data, now: n); let t = o.sentence(now: n, clock: clock); print("[\(label)]", t.headline, "|", t.detail) }
 try rain({ _ in 0 }, "trocken bis 17")
 try rain({ (17...23).contains($0) ? 20 : 0 }, "gleich 35 min")
 try rain({ $0 >= 17 ? 20 : 0 }, "Ende offen/Modell")
 try rain({ $0 <= 17 ? 20 : 0 }, "gerade, endet")
 try rain({ $0 == 18 ? 4 : 1 }, "Störung")
 try rain({ _ in 30 }, "Dauerregen Radar")
 let q = data.quarters; data.quarters = []; try rain({ _ in 0 }, "ohne Viertelstunden"); let h2 = data.hours
 data.hours = h2.map { var x=$0; x.rain=0; return x }; try rain({ _ in 0 }, "ganz trocken"); try rain({ $0 < 14 ? 20:0 }, "endet dann trocken")
 data.hours = h2; data.quarters = q; try rain({ _ in 0 }, "x")
 for i in Insights.all(data, indoor: Indoor(), now: now) { print("-", i.title, ":", i.text) }
 print("  spät:"); for i in Insights.all(data, indoor: Indoor(), now: D("2026-12-25T20:30:00Z")) { print("-", i.title, ":", i.text) }
 var bare = WeatherData(place: P, timeZone: "Europe/Berlin"); bare.measured = meas
 check(RainOutlook(data: bare, now: now).sentence(now: now, clock: clock).headline == "Gerade keine Regenvorhersage", "Ohne Daten kein Versprechen")
 bare.radar = data.radar; bare.radarTime = data.radarTime; print("nur Radar:", RainOutlook(data: bare, now: now).sentence(now: now, clock: clock))
 // Frost, klar und kalt
 var cold = data; cold.hours = hrs.map { var x=$0; x.temp -= 9; x.dew = x.temp-1.5; x.cloud=5; x.wind=4; x.rain=0; x.sky = .clear; return x }
 check(Insights.frost(cold, evening: now)?.risk == .likely, "Frost wahrscheinlich"); check(Insights.frost(data, evening: now)?.risk == FrostRisk.none, "kein Frost", Insights.frost(data, evening: now) as Any)
 for i in Insights.all(cold, indoor: Indoor(), now: now) { print("- kalt", i.title, ":", i.text) }
 var hot = data; hot.hours = hrs.map { var x=$0; x.temp = x.temp*1.5+12; x.dew=14; x.humidity=50; x.rain=0; return x }
 hot.air = (0..<48).map { AirHour(time: Date(timeIntervalSince1970: t0+Double($0)*3600), uv: max(0, 8.2 - abs(Double($0 % 24)-13)*1.3), pollen: ["birch":60]) }
 for i in Insights.all(hot, indoor: Indoor(temp:24, humidity:50), now: now) { print("- heiß", i.title, ":", i.text) }
 // Aktuell, echte Struktur
 let cur = try BrightSky.parseCurrent(Data(#"{"weather":{"source_id":1,"timestamp":"2026-12-25T13:30:00+00:00","cloud_cover":100,"condition":"rain","temperature":11.7,"dew_point":10.7,"relative_humidity":94,"pressure_msl":1027.4,"visibility":8894,"precipitation_10":0.0,"wind_speed_10":17.3,"wind_gust_speed_10":29.5,"wind_direction_10":260,"fallback_source_ids":{"cloud_cover":2}},"sources":[{"id":1,"station_name":"Solingen-Hohenscheid","distance":3337},{"id":2,"station_name":"Wuppertal","distance":14251}]}"#.utf8))
 check(cur.station == "Solingen-Hohenscheid" && cur.humidity == 94, "Messung", cur)
 data.measured = cur; let c = data.now(now)!; print("Jetzt", c.temp, c.feels, c.sky); check(c.sky == .cloudy, "Radar trocken schlägt condition rain")
 let al = try BrightSky.parseAlerts(Data(#"{"alerts":[{"id":1,"alert_id":"a","status":"actual","effective":"2026-12-25T10:00:00+00:00","onset":"2026-12-25T18:00:00+00:00","expires":null,"severity":"minor","event_de":"FROST","headline_de":"Amtliche WARNUNG vor FROST","description_de":"x","instruction_de":null},{"id":2,"alert_id":"b","status":"actual","effective":"2026-12-25T10:00:00+00:00","onset":"2026-12-25T18:00:00+00:00","expires":"2026-12-25T19:00:00+00:00","severity":"severe","event_de":"STURM","headline_de":"S","description_de":"x"}],"location":{"name":"Stadt Solingen","name_short":"Solingen"}}"#.utf8))
 check(al.alerts.count == 2 && al.alerts[0].id == "b" && al.town == "Solingen", "Warnungen", al)
 check(try! BrightSky.parseAlerts(Data(#"{"alerts":[],"location":null}"#.utf8)).alerts.isEmpty, "keine Warnung")
 let mos = try BrightSky.parseMosmix(Data(#"{"weather":[{"timestamp":"2026-12-26T12:00:00+00:00","precipitation":0.0,"temperature":11.6,"wind_speed":13.0,"cloud_cover":83,"dew_point":8.9,"relative_humidity":null,"wind_gust_speed":25.9,"condition":"dry","precipitation_probability":4},{"timestamp":"2026-12-26T13:00:00+00:00","precipitation":0.7,"temperature":11.0,"wind_speed":13.0,"cloud_cover":90,"dew_point":9,"condition":"rain","precipitation_probability":60}],"sources":[]}"#.utf8))
 check(mos[0].rain == 0.7 && mos[0].prob == 60 && near(mos[0].humidity, 83.5, 1.5), "MOSMIX", mos[0])
 // Radarbild
 let v = Data([20,0,0,0, 0,0,200,0] + [UInt8](repeating: 0, count: 502*502*2-8))
 let film = RadarMovie(top: 325, left: 78, width: 501, height: 501, frames: [.init(time: now, values: v)], issued: now)
 let start = Date(); let img = RadarImage(movie: film, center: P); print("Bild", img.width, img.height, "leer:", img.lookup.filter{ $0 < 0 }.count, "s:", Date().timeIntervalSince(start))
 let mid = img.lookup[(img.height/2)*img.width + img.width/2]; let pp = RadarGrid.pixel(lat: P.lat, lon: P.lon); print("Mitte", Int(mid) % 501 + 78, Int(mid)/501 + 325, pp)
 check(img.pixels(film.frames[0]).count == img.width*img.height*4, "Pixel")
 let maxRow = film.height*film.width; check(img.lookup.allSatisfy { $0 < maxRow }, "Grenzen")
 // Trefferquote
 let obsStart = D("2026-12-01T23:00:00Z"); var obs: [PastHour] = []; for i in 0..<480 { let w: Double = Double(i)/24*6.283; let r: Double = (i/24) % 2 == 0 ? 0.2 : 0; obs.append(PastHour(time: obsStart.addingTimeInterval(Double(i)*3600), temp: 5+3*sin(w), rain: r)) }
 let fc = obs.map { PastHour(time: $0.time, temp: $0.temp-1, rain: 0) }
 let sc = Accuracy.score(fc, observed: obs, source: .icon, lead: 1, clock: clock, now: now)!; print(sc, sc.percent)
 check(sc.days == 20 && sc.tempHits == 20 && near(sc.bias,-1,0.01) && sc.rainHits == 10 && sc.percent == 75, "Trefferquote")
 // Sommerzeit-Umstellung
 check(clock.day(D("2027-03-27T12:00:00Z"), plus: 1) == D("2027-03-27T23:00:00Z") && clock.day(D("2027-03-28T12:00:00Z"), plus: 1) == D("2027-03-28T22:00:00Z"), "Zeitumstellung")
 check(near(Physics.feelsLike(temp: 0, wind: 30, humidity: 80), -6.5, 0.3), "Windchill", Physics.feelsLike(temp: 0, wind: 30, humidity: 80))
 check(near(Physics.absoluteHumidity(temp: 21, humidity: 50), 9.2, 0.2), "abs. Feuchte"); check(near(Physics.dewPoint(temp: 21, humidity: 50), 10.2, 0.2), "Taupunkt")
 let enc = try JSONEncoder().encode(data); _ = try JSONDecoder().decode(WeatherData.self, from: enc)
 print(fails == 0 ? "ALLE TESTS OK" : "\(fails) FEHLER")
 if CommandLine.arguments.contains("--live") { await live() }
 if fails > 0 { exit(1) }
} }

/// Fragt jede Quelle einmal echt ab. Störungen sind eine Warnung und kein Fehler im Code.
func live() async {
 let now = Date(), data = await WeatherService.load(.solingen, previous: nil, now: now)
 print("--- Echte Daten für Solingen ---")
 for source in Source.allCases {
  let s = data.status[source.rawValue]
  print(s?.ok == true ? "OK    \(source.name)" : "::warning::Quelle gestört: \(source.name) (\(s?.message ?? "keine Antwort"))")
 }
 if let c = data.now(now) { print("Jetzt \(Format.decimal(c.temp))°, \(c.sky.text), Station \(c.measured?.station ?? "keine")") }
 let t = RainOutlook(data: data, now: now).sentence(now: now, clock: data.clock); print(t.headline, "|", t.detail)
 for d in data.upcomingDays(now) { print(data.clock.dayName(d.date, now: now), Format.whole(d.low), Format.whole(d.high), Format.rain(d.rain), "\(d.prob ?? -1) %", d.sky.text, d.confidence?.text ?? "-", "Modelle: \(d.modelCount)") }
 for i in Insights.all(data, indoor: Indoor(), now: now) { print("- \(i.title): \(i.text)") }
 print("Luftwerte: \(data.air.count) Stunden, AQI \(data.air.last { $0.time <= now }?.aqi ?? -1), UV \(data.air.compactMap(\.uv).max() ?? -1), Pollen \(data.air.last { $0.time <= now }?.pollen ?? [:])")
 do {
  let r = try await Accuracy.report(place: .solingen, timeZone: data.timeZone, now: now)
  for s in r.scores { print("Trefferquote \(s.source.name), \(s.lead) Tage vorher: \(s.percent) %, Abweichung \(Format.decimal(s.tempError))°, \(s.days) Tage") }
 } catch { print("::warning::Trefferquote nicht verfügbar: \(error)") }
}
