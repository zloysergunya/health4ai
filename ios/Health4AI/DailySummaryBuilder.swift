#if H4A_SHEETS
// Compiled only with H4A_SHEETS (on in Debug and Release since 1.0.1; see docs/sheets-build-gate.md).
import Foundation
import CoreLocation
import HealthKit
import os

// Builds the Google Sheets destination's rows on device. Daily totals come from
// HKStatisticsCollectionQuery, which dedupes overlapping sources (iPhone + Watch steps)
// the same way the Health app does; sleep uses SleepMath's union for the same reason.

/// The person's preferred units, fixed when their sheet is created so a column never
/// changes meaning half way down.
struct SheetUnits: Codable, Equatable {
    var miles: Bool
    var pounds: Bool

    var distanceUnit: HKUnit { miles ? .mile() : .meterUnit(with: .kilo) }
    var massUnit: HKUnit { pounds ? .pound() : .gramUnit(with: .kilo) }
    var distanceLabel: String { miles ? "mi" : "km" }
    var massLabel: String { pounds ? "lb" : "kg" }

    static func preferred(from store: HKHealthStore) async -> SheetUnits {
        let distance = HKQuantityType(.distanceWalkingRunning)
        let mass = HKQuantityType(.bodyMass)
        let prefs = (try? await store.preferredUnits(for: [distance, mass])) ?? [:]
        return SheetUnits(miles: prefs[distance] == .mile(), pounds: prefs[mass] == .pound())
    }
}

enum SheetLayout {
    static let dailyTab = SheetTabs.daily
    static let workoutsTab = SheetTabs.workouts
    static let aboutTab = SheetTabs.about

    static func dailyHeader(_ u: SheetUnits) -> [String] {
        ["Date", "Steps", "Distance (\(u.distanceLabel))", "Active energy (kcal)", "Exercise (min)",
         "Stand hours", "Flights climbed", "Resting HR (bpm)", "Avg HR (bpm)", "HRV (ms)",
         "Sleep (h)", "In bed (h)", "Workouts", "Workout time (min)",
         "Weight (\(u.massLabel))", "VO2 max (mL/kg/min)"]
    }

    static func workoutsHeader(_ u: SheetUnits) -> [String] {
        ["Date", "Start", "Type", "Duration (min)", "Active energy (kcal)",
         "Distance (\(u.distanceLabel))", "Source", "Workout ID"]
    }

    /// A column dictionary for whoever reads the sheet, person or AI connector.
    static func about(_ u: SheetUnits) -> [[String]] {
        [["Column", "Meaning"],
         ["Daily tab", "One row per day in your device's time zone, from the Health app. The last few days are refreshed on every sync as late data arrives."],
         ["Steps / Distance / Active energy / Exercise / Flights", "Totals for the day, with overlapping devices counted once."],
         ["Stand hours", "Hours in the day with a stand recorded (Apple Watch)."],
         ["Resting HR / Avg HR / HRV", "Averages of the day's readings. HRV is SDNN in milliseconds."],
         ["Sleep / In bed", "The night ending on this date (noon to noon), with overlapping devices counted once."],
         ["Weight / VO2 max", "Most recent reading that day."],
         ["Blank cell", "No data that day. Blank never means zero."],
         ["Workouts tab", "One row per workout. Workout ID is how health4ai avoids duplicates; please leave it."],
         ["Sleep stages tab", "Added when you choose it in the app. One row per sleep record: each stretch of in bed, awake, core, deep or REM, with its start and end. Night is the date you woke up, the same night as the Daily tab's Sleep column. Records from every device are listed, so a night tracked by a Watch and a ring appears twice; the Daily tab counts it once. \"Asleep (no stage)\" is sleep recorded before stages existed. Record ID is how health4ai avoids duplicates; please leave it."],
         ["All data tab", "Added when you choose it in the app. One row per day and metric, for everything else in Health that health4ai can read: nutrition, body measurements, vitals, mobility, hearing, cycle tracking, symptoms and more. Value is the day's total for things that add up (water, cycling distance) and the day's average for readings (blood oxygen, blood pressure), with that day's lowest and highest reading in Min and Max. Percentages are fractions, so 0.97 is 97%. For logged events such as symptoms, Value is how many were recorded that day. For those, Min and Max are Health's own value codes, and a second row gives the minutes where the event has a length (mindful minutes). ECGs and audiograms are counted; State of Mind is the day's average from -1 (very unpleasant) to 1 (very pleasant); Move, Exercise and Stand Goal are your ring goals. Recent days are refreshed as late data arrives. Row ID is how health4ai finds a row again; please leave it."],
         ["Workout details tab", "Added with the All data tab. One row per workout and figure: everything Health recorded for that workout, such as heart rate (average in Value, lowest and highest in Min and Max), distance, energy, power, cadence, elevation and weather. Heart Rate Zone 1 to 5 are minutes in each zone, worked out by health4ai (Health does not provide them): zones 2 to 5 start at 60%, 70%, 80% and 90% of the way from your resting heart rate (the latest reading in the 30 days before the workout) to a maximum of 220 minus your age, and zone 1 is everything below; with no resting reading they are shares of the maximum. They need your date of birth, can differ from the zones your Watch shows, and leave out stretches where no heart rate was recorded. Workout ID matches the Workouts tab."],
         ["Workout intervals tab", "Added with the All data tab. One row per lap, segment or activity of a workout, with its length, distance, pace and heart rate. A Watch marks a segment at every kilometre and at every mile, so both appear; Distance says which a row is."],
         ["Workout heart rate tab", "Added when you choose it in the app. Every heart-rate reading taken during a workout, about one every 5 seconds from a Watch. Workout ID matches the Workouts tab. Stops growing at 600,000 rows. Heart rate outside workouts is only in the Daily tab's daily average."],
         ["Workout routes tab", "Added when you choose it in the app. Where each workout went: one GPS point about every 10 seconds, with altitude and speed. Workout ID matches the Workouts tab. Stops growing at 200,000 rows. Anyone who can open this sheet can see these places."],
         ["Records tab", "Added with the All data tab. One row per record in Health, with its start, end, value, source app or device, and in Detail everything else Health stores about it. Value is Health's own code for logged events (Unit says code). Types that average more than 24 records a day, such as heart rate, steps and energy from a Watch, are not listed one by one; their daily figures are in the All data tab. The tab stops growing at 300,000 rows. Sleep and workouts have their own tabs. ECG rows give the average heart rate, not the waveform; heartbeat series give the number of beats."],
         ["Profile tab", "Added with the All data tab: date of birth, sex, blood type, skin type, wheelchair use and what your Move ring counts, where you have set them in Health and allowed them, and the medications you chose to share."],
         ["Units", "Distance in \(u.distanceLabel), weight in \(u.massLabel), energy in kcal."],
         ["Rebuilds", "After some updates health4ai rebuilds the Daily tab from your Health data: it rewrites the data rows in columns A to P, so anything typed into them is replaced, and dated rows left below the rebuilt table are removed. Keep your own notes in another tab or to the right of column P. The Workouts tab is never cleared; workouts are only added, and their type names tidied."],
         ["Privacy", "Written straight from your device to your Google Drive. It never passes through a health4ai server."]]
    }
}

/// What the last first-connect or rebuild found as each type's oldest sample, shown on the
/// Sheets Home card so a sheet that starts later than expected says which type set the start.
struct HistoryFound: Codable, Equatable {
    struct Entry: Codable, Equatable {
        let label: String
        /// "YYYY-MM-DD", nil when HealthKit returned no samples (or the query failed).
        let oldest: String?
        let failed: Bool
    }
    let checked: Date
    let entries: [Entry]
    /// What the last foreground pass did with the history: rebuilt, skipped, failed (with the
    /// error and retry time). Without it, dates found from 2014 next to a sheet still starting
    /// later would not say why (code review 2026-10-02).
    var outcome: String?

    private static let key = "hkb.sheetsHistoryFound"
    static func record(checked: Date, entries: [Entry]) {
        HistoryFound(checked: checked, entries: entries, outcome: load()?.outcome).save()
    }
    static func recordOutcome(_ text: String) {
        var found = load() ?? HistoryFound(checked: Date(), entries: [], outcome: nil)
        found.outcome = text
        found.save()
    }
    static func load() -> HistoryFound? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(HistoryFound.self, from: data)
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

final class DailySummaryBuilder {
    private static let logger = Logger(subsystem: "com.jglittell.health4ai", category: "SheetsSink")
    /// Every type this builder queries. HealthKit THROWS "Authorization not determined" for a
    /// type the app never asked about (it only hides a DENIED read as empty), so the Sheets
    /// connect flow requests this set on top of the chosen scope, and SheetsSink checks it
    /// before a pass. Stand hours are in neither scope, which is how build 54 failed.
    static let readTypes: Set<HKSampleType> = [
        HKQuantityType(.stepCount), HKQuantityType(.distanceWalkingRunning),
        HKQuantityType(.activeEnergyBurned), HKQuantityType(.appleExerciseTime),
        HKQuantityType(.flightsClimbed), HKQuantityType(.restingHeartRate),
        HKQuantityType(.heartRate), HKQuantityType(.heartRateVariabilitySDNN),
        HKQuantityType(.bodyMass), HKQuantityType(.vo2Max),
        HKCategoryType(.appleStandHour), HKCategoryType(.sleepAnalysis),
        HKWorkoutType.workoutType()
    ]

    /// Every quantity and category identifier in the iOS 27 SDK's HKTypeIdentifiers.h, without
    /// its "HK...TypeIdentifier" prefix. Kept as strings so a type newer than the phone's iOS
    /// simply does not resolve, with no availability check per type.
    static let quantityNames = [
        "ActiveEnergyBurned", "AppleExerciseTime", "AppleMoveTime", "AppleSleepingBreathingDisturbances",
        "AppleSleepingWristTemperature", "AppleStandTime", "AppleWalkingSteadiness", "AtrialFibrillationBurden",
        "BasalBodyTemperature", "BasalEnergyBurned", "BloodAlcoholContent", "BloodGlucose", "BloodPressureDiastolic",
        "BloodPressureSystolic", "BodyFatPercentage", "BodyMass", "BodyMassIndex", "BodyTemperature",
        "CrossCountrySkiingSpeed", "CyclingCadence", "CyclingFunctionalThresholdPower", "CyclingPower",
        "CyclingSpeed", "DietaryBiotin", "DietaryCaffeine", "DietaryCalcium", "DietaryCarbohydrates",
        "DietaryChloride", "DietaryCholesterol", "DietaryChromium", "DietaryCopper", "DietaryEnergyConsumed",
        "DietaryFatMonounsaturated", "DietaryFatPolyunsaturated", "DietaryFatSaturated", "DietaryFatTotal",
        "DietaryFiber", "DietaryFolate", "DietaryIodine", "DietaryIron", "DietaryMagnesium", "DietaryManganese",
        "DietaryMolybdenum", "DietaryNiacin", "DietaryPantothenicAcid", "DietaryPhosphorus", "DietaryPotassium",
        "DietaryProtein", "DietaryRiboflavin", "DietarySelenium", "DietarySodium", "DietarySugar", "DietaryThiamin",
        "DietaryVitaminA", "DietaryVitaminB12", "DietaryVitaminB6", "DietaryVitaminC", "DietaryVitaminD",
        "DietaryVitaminE", "DietaryVitaminK", "DietaryWater", "DietaryZinc", "DistanceCrossCountrySkiing",
        "DistanceCycling", "DistanceDownhillSnowSports", "DistancePaddleSports", "DistanceRowing",
        "DistanceSkatingSports", "DistanceSwimming", "DistanceWalkingRunning", "DistanceWheelchair",
        "ElectrodermalActivity", "EnvironmentalAudioExposure", "EnvironmentalSoundReduction",
        "EstimatedWorkoutEffortScore", "FlightsClimbed", "ForcedExpiratoryVolume1", "ForcedVitalCapacity",
        "HeadphoneAudioExposure", "HeartRate", "HeartRateRecoveryOneMinute", "HeartRateVariabilityRMSSD",
        "HeartRateVariabilitySDNN", "Height", "InhalerUsage", "InsulinDelivery", "LeanBodyMass", "NikeFuel",
        "NumberOfAlcoholicBeverages", "NumberOfTimesFallen", "OxygenSaturation", "PaddleSportsSpeed",
        "PeakExpiratoryFlowRate", "PeripheralPerfusionIndex", "PhysicalEffort", "PushCount", "RespiratoryRate",
        "RestingHeartRate", "RowingSpeed", "RunningGroundContactTime", "RunningPower", "RunningSpeed",
        "RunningStrideLength", "RunningVerticalOscillation", "SixMinuteWalkTestDistance", "StairAscentSpeed",
        "StairDescentSpeed", "StepCount", "SwimmingStrokeCount", "TimeInDaylight", "UVExposure", "UnderwaterDepth",
        "VO2Max", "WaistCircumference", "WalkingAsymmetryPercentage", "WalkingDoubleSupportPercentage",
        "WalkingHeartRateAverage", "WalkingSpeed", "WalkingStepLength", "WaterTemperature", "WorkoutEffortScore"
    ]
    static let categoryNames = [
        "AbdominalCramps", "Acne", "AppetiteChanges", "AppleStandHour", "AppleWalkingSteadinessEvent",
        "AudioExposureEvent", "BladderIncontinence", "BleedingAfterMenopause", "BleedingAfterPregnancy",
        "BleedingDuringPregnancy", "Bloating", "BreastPain", "CervicalMucusQuality", "ChestTightnessOrPain", "Chills",
        "Constipation", "Contraceptive", "Coughing", "Diarrhea", "Dizziness", "DrySkin",
        "EnvironmentalAudioExposureEvent", "Fainting", "Fatigue", "Fever", "GeneralizedBodyAche", "HairLoss",
        "HandwashingEvent", "Headache", "HeadphoneAudioExposureEvent", "Heartburn", "HighHeartRateEvent",
        "HotFlashes", "HypertensionEvent", "InfrequentMenstrualCycles", "IntermenstrualBleeding",
        "IrregularHeartRhythmEvent", "IrregularMenstrualCycles", "Lactation", "LossOfSmell", "LossOfTaste",
        "LowCardioFitnessEvent", "LowHeartRateEvent", "LowerBackPain", "MemoryLapse", "MenopausalState",
        "MenstrualFlow", "MindfulSession", "MoodChanges", "Nausea", "NightSweats", "OvulationTestResult",
        "PelvicPain", "PersistentIntermenstrualBleeding", "Pregnancy", "PregnancyTestResult",
        "ProgesteroneTestResult", "ProlongedMenstrualPeriods", "RapidPoundingOrFlutteringHeartbeat", "RunnyNose",
        "SexualActivity", "ShortnessOfBreath", "SinusCongestion", "SkippedHeartbeat", "SleepAnalysis",
        "SleepApneaEvent", "SleepChanges", "SoreThroat", "ToothbrushingEvent", "VaginalDryness", "Vomiting",
        "Wheezing"
    ]

    /// Everything the All data choice reads as samples: every quantity and category Health
    /// has, and the record kinds that are neither, less what the Daily, Workouts and Sleep
    /// stages tabs already show.
    static let allDataTypes: Set<HKSampleType> = {
        var types = HealthKitManager.allSampleTypes()
        types.formUnion(quantityNames.compactMap { HKObjectType.quantityType(forIdentifier: .init(rawValue: "HKQuantityTypeIdentifier" + $0)) })
        types.formUnion(categoryNames.compactMap { HKObjectType.categoryType(forIdentifier: .init(rawValue: "HKCategoryTypeIdentifier" + $0)) })
        types.formUnion([HKObjectType.electrocardiogramType(), HKObjectType.audiogramSampleType(), HKSeriesType.heartbeat(),
                         HKObjectType.visionPrescriptionType()])
        if let cda = HKObjectType.documentType(forIdentifier: .CDA) { types.insert(cda) }
        if #available(iOS 18.0, *) {
            types.formUnion([HKSampleType.stateOfMindType(), HKScoredAssessmentType(.GAD7), HKScoredAssessmentType(.PHQ9)])
        }
        if #available(iOS 26.0, *) { types.insert(HKObjectType.medicationDoseEventType()) }
        return types.subtracting(readTypes)
    }()

    /// What the All data choice reads that is not a sample: ring goals and the Health profile.
    static let profileTypes: Set<HKObjectType> = [
        HKObjectType.activitySummaryType(), HKCharacteristicType(.dateOfBirth), HKCharacteristicType(.biologicalSex),
        HKCharacteristicType(.bloodType), HKCharacteristicType(.fitzpatrickSkinType), HKCharacteristicType(.wheelchairUse),
        HKCharacteristicType(.activityMoveMode)]

    /// True for a type the ordinary request must leave out, or HealthKit raises and the app
    /// crashes: prescriptions are handed over one at a time, and doses are readable only for
    /// the medications chosen that way. Reading these never fails a pass.
    static func sharedPerObject(_ type: HKObjectType) -> Bool {
        type.requiresPerObjectAuthorization() || type.identifier == "HKMedicationDoseEventTypeIdentifierMedicationDoseEvent"
    }

    /// Types iOS lets the person hand over one object at a time (prescriptions, medications).
    static let perObjectTypes: [HKObjectType] = {
        var types: [HKObjectType] = allDataTypes.filter { $0.requiresPerObjectAuthorization() }
        if #available(iOS 26.0, *) { types.append(HKObjectType.userAnnotatedMedicationType()) }
        return types
    }()

    /// What a pass needs iOS to have been asked for: the daily set, and everything the All
    /// data and Workout routes choices read while they are switched on.
    static var requiredTypes: Set<HKObjectType> {
        let daily = Set<HKObjectType>(readTypes)
        let choices = SheetsSaveChoices.load()
        let all = Set<HKObjectType>(allDataTypes.filter { !sharedPerObject($0) }).union(profileTypes)
        return daily.union(choices.allData ? all : []).union(choices.routes ? [HKSeriesType.workoutRoute()] : [])
    }

    private let store: HKHealthStore
    private let calendar: Calendar

    init(store: HKHealthStore, calendar: Calendar = .current) {
        self.store = store
        self.calendar = calendar
    }

    /// The four types the Sheets card names in "History found from"; every other read type is
    /// summarised as one "Other types" line (weight, HRV, resting HR, VO2 max, ...).
    private static let namedHistoryTypes: [(HKSampleType, String)] = [
        (HKQuantityType(.stepCount), "Steps"), (HKQuantityType(.heartRate), "Heart rate"),
        (HKCategoryType(.sleepAnalysis), "Sleep"), (HKWorkoutType.workoutType(), "Workouts")]

    /// Earliest day worth sweeping on a first connect: the oldest sample of ANY type the sheet
    /// reads, capped at ten years back so a first sync always finishes. Until 1.0.3 only steps,
    /// heart rate, sleep and workouts were asked, so someone whose data came from a scale or an
    /// HRV app started at today and was told "No health data found". THROWS if any type's
    /// query fails (locked device, cancelled background task): starting from the other types'
    /// oldest day would silently leave the earlier history out of the sheet.
    func earliestDataDay(now: Date = Date()) async throws -> Date {
        let today = calendar.startOfDay(for: now)
        let floor = calendar.date(byAdding: .year, value: -10, to: today)!
        let named = Self.namedHistoryTypes
        let others = Self.readTypes.subtracting(named.map(\.0)).sorted { $0.identifier < $1.identifier }
        var results: [SweepStart.TypeResult] = []
        var found: [HistoryFound.Entry] = []
        // A cancelled or locked-device pass fails every type; keep the last good record then.
        defer { if found.contains(where: { !$0.failed }) { HistoryFound.record(checked: now, entries: found) } }
        for (type, label) in named {
            let result = await oldestSample(of: type)
            results.append(result)
            found.append(entry(label: label, [result]))
        }
        var otherResults: [SweepStart.TypeResult] = []
        for type in others { otherResults.append(await oldestSample(of: type)) }
        results += otherResults
        found.append(entry(label: "Other types", otherResults))
        return try SweepStart.resolve(results, today: today, floor: floor, calendar: calendar)
    }

    private func oldestSample(of type: HKSampleType) async -> SweepStart.TypeResult {
        let d = HKSampleQueryDescriptor(predicates: [.sample(type: type)],
                                        sortDescriptors: [SortDescriptor(\.startDate, order: .forward)], limit: 1)
        do {
            let first = try await d.result(for: store).first
            Self.logger.info("earliest \(type.identifier, privacy: .public): \(first?.startDate.description ?? "none", privacy: .public)")
            return .success(first?.startDate)
        } catch {
            Self.logger.error("earliest \(type.identifier, privacy: .public) query failed: \(error.localizedDescription, privacy: .public)")
            return .failure(error)
        }
    }

    /// One card line for a group of types: the oldest date found, or failed if any query failed.
    private func entry(label: String, _ results: [SweepStart.TypeResult]) -> HistoryFound.Entry {
        var oldest: Date?
        var failed = false
        for r in results {
            switch r {
            case .success(let date): if let date, oldest.map({ date < $0 }) ?? true { oldest = date }
            case .failure: failed = true
            }
        }
        return .init(label: label, oldest: oldest.map { DayKey.string(for: $0, calendar: calendar) }, failed: failed)
    }

    /// One Daily row per day in [start, end], each beginning with its date key, and the cells
    /// HealthKit refused to read (see RangeSplit), which are left blank.
    func dailyRows(from start: Date, through end: Date, units: SheetUnits) async throws -> DailyChunk {
        let days = DayKey.days(from: start, through: end, calendar: calendar)
        guard let first = days.first, let last = days.last else { return DailyChunk(rows: []) }
        let rangeEnd = calendar.date(byAdding: .day, value: 1, to: last)!

        async let steps = collection(.stepCount, .cumulativeSum, days)
        async let distance = collection(.distanceWalkingRunning, .cumulativeSum, days)
        async let energy = collection(.activeEnergyBurned, .cumulativeSum, days)
        async let exercise = collection(.appleExerciseTime, .cumulativeSum, days)
        async let flights = collection(.flightsClimbed, .cumulativeSum, days)
        async let resting = collection(.restingHeartRate, .discreteAverage, days)
        async let heart = collection(.heartRate, .discreteAverage, days)
        async let hrv = collection(.heartRateVariabilitySDNN, .discreteAverage, days)
        async let weight = collection(.bodyMass, .mostRecent, days)
        async let vo2 = collection(.vo2Max, .mostRecent, days)
        async let stand = standHours(first, rangeEnd)
        async let sleep = sleepByDay(days)
        async let workouts = workouts(from: first, to: rangeEnd)

        let (s, di, en, ex, fl, rhr, hr, hv, wt, vo) =
            try await (steps, distance, energy, exercise, flights, resting, heart, hrv, weight, vo2)
        let (st, sl, wk) = try await (stand, sleep, workouts)

        var unread: [String: [String]] = [:]
        for (label, stats) in [("Steps", s), ("Distance", di), ("Active energy", en), ("Exercise", ex),
                               ("Flights climbed", fl), ("Resting HR", rhr), ("Avg HR", hr), ("HRV", hv),
                               ("Weight", wt), ("VO2 max", vo)] where !stats.failedDays.isEmpty {
            assert(DailyColumn.index[label] != nil, "\(label) missing from DailyColumn.index")
            unread[label] = stats.failedDays.map { DayKey.string(for: $0, calendar: calendar) }
        }

        let bpm = HKUnit.count().unitDivided(by: .minute())
        let vo2Unit = HKUnit.literUnit(with: .milli).unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute()))
        var workoutsByDay: [String: (count: Int, minutes: Double)] = [:]
        for w in wk {
            let key = DayKey.string(for: w.startDate, calendar: calendar)
            let prev = workoutsByDay[key] ?? (0, 0)
            workoutsByDay[key] = (prev.count + 1, prev.minutes + w.duration / 60)
        }

        let rows = days.map { day in
            let key = DayKey.string(for: day, calendar: calendar)
            let workoutsToday = workoutsByDay[key]
            return [
                key,
                SheetCell.number(s.statistics(for: day)?.sumQuantity()?.doubleValue(for: .count()), decimals: 0),
                SheetCell.number(di.statistics(for: day)?.sumQuantity()?.doubleValue(for: units.distanceUnit), decimals: 2),
                SheetCell.number(en.statistics(for: day)?.sumQuantity()?.doubleValue(for: .kilocalorie()), decimals: 0),
                SheetCell.number(ex.statistics(for: day)?.sumQuantity()?.doubleValue(for: .minute()), decimals: 0),
                SheetCell.number(st[key].map(Double.init), decimals: 0),
                SheetCell.number(fl.statistics(for: day)?.sumQuantity()?.doubleValue(for: .count()), decimals: 0),
                SheetCell.number(rhr.statistics(for: day)?.averageQuantity()?.doubleValue(for: bpm), decimals: 0),
                SheetCell.number(hr.statistics(for: day)?.averageQuantity()?.doubleValue(for: bpm), decimals: 0),
                SheetCell.number(hv.statistics(for: day)?.averageQuantity()?.doubleValue(for: .secondUnit(with: .milli)), decimals: 0),
                SheetCell.number(sl[key].map { $0.asleep / 3600 }, decimals: 2),
                SheetCell.number(sl[key].map { $0.inBed / 3600 }, decimals: 2),
                SheetCell.number(workoutsToday.map { Double($0.count) }, decimals: 0),
                SheetCell.number(workoutsToday?.minutes, decimals: 0),
                SheetCell.number(wt.statistics(for: day)?.mostRecentQuantity()?.doubleValue(for: units.massUnit), decimals: 1),
                SheetCell.number(vo.statistics(for: day)?.mostRecentQuantity()?.doubleValue(for: vo2Unit), decimals: 1),
            ]
        }
        return DailyChunk(rows: rows, unread: unread)
    }

    /// Workouts tab rows for workouts that started in [start, end).
    func workoutRows(from start: Date, to end: Date, units: SheetUnits) async throws -> [[String]] {
        let time = DateFormatter()
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "HH:mm"
        // Derived from the canonical double-counted list so a new distance type added there is
        // picked up here too, instead of a second hand-kept copy drifting (Reviewboard C).
        let distanceTypes: [HKQuantityType] = HealthKitManager.doubleCountedActivityIdentifiers
            .filter { $0.hasPrefix("HKQuantityTypeIdentifierDistance") }
            .sorted()
            .map { HKQuantityType(HKQuantityTypeIdentifier(rawValue: $0)) }
        return try await workouts(from: start, to: end).map { w in
            let energy = w.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
            let distance = distanceTypes.lazy
                .compactMap { w.statistics(for: $0)?.sumQuantity()?.doubleValue(for: units.distanceUnit) }
                .first
            return [DayKey.string(for: w.startDate, calendar: calendar), time.string(from: w.startDate),
                    SheetCell.text(WorkoutName.display(fromIdentifier: w.workoutActivityType.name)), SheetCell.number(w.duration / 60, decimals: 0),
                    SheetCell.number(energy, decimals: 0), SheetCell.number(distance, decimals: 2),
                    SheetCell.text(w.sourceRevision.source.name), w.uuid.uuidString]
        }
    }

    /// Start of the oldest sleep record, nil when there is none.
    func oldestSleepRecord() async throws -> Date? {
        let d = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis))],
                                        sortDescriptors: [SortDescriptor(\.startDate, order: .forward)], limit: 1)
        return try await d.result(for: store).first?.startDate
    }

    /// Sleep stages tab rows: every sleep record that STARTS in the nights `from` through
    /// `through`. Strict start, so a record on a chunk boundary is in exactly one chunk.
    /// Records are not merged: a Watch and a ring logging the same night both appear, with
    /// their Source, because a person comparing devices wants exactly that.
    func sleepStageRows(nights from: Date, through: Date) async throws -> [[String]] {
        let start = SleepMath.window(for: from, calendar: calendar).start
        let end = SleepMath.window(for: through, calendar: calendar).end
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let d = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: predicate)],
                                        sortDescriptors: [SortDescriptor(\.startDate)])
        let time = DateFormatter()
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "yyyy-MM-dd HH:mm"   // USER_ENTERED reads this as a date-time
        return try await d.result(for: store).map { s in
            [SleepMath.night(for: s.startDate, calendar: calendar), SleepStageLayout.stage(rawValue: s.value),
             time.string(from: s.startDate), time.string(from: s.endDate),
             SheetCell.number(max(0, s.endDate.timeIntervalSince(s.startDate)) / 60, decimals: 1),
             SheetCell.text(s.sourceRevision.source.name), s.uuid.uuidString]
        }
    }

    // MARK: All data tab

    func oldestAllDataSample() async throws -> Date? {
        var oldest: Date?
        for type in Self.allDataTypes.union([HKWorkoutType.workoutType()]) where !Self.sharedPerObject(type) {
            if let date = try await oldestSample(of: type).get(), oldest.map({ date < $0 }) ?? true { oldest = date }
        }
        return oldest
    }

    /// "HKQuantityTypeIdentifierDietaryVitaminB12" -> "Dietary Vitamin B12".
    private static func metricName(_ identifier: String) -> String {
        var name = identifier
        if let cut = name.range(of: "TypeIdentifier"), cut.upperBound < name.endIndex { name = String(name[cut.upperBound...]) }
        for prefix in ["HKMetadataKey", "HK"] where name.hasPrefix(prefix) { name = String(name.dropFirst(prefix.count)); break }
        return SheetCell.text(WorkoutName.display(fromIdentifier: name.replacingOccurrences(of: "TypeIdentifier", with: "")))
    }

    /// The samples of one type. A per-object type the person shared nothing of reads as empty.
    private func samples(of type: HKSampleType, _ predicate: NSPredicate, limit: Int? = nil) async throws -> [HKSample] {
        let d = HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: predicate)],
                                        sortDescriptors: [SortDescriptor(\.startDate)], limit: limit)
        return Self.sharedPerObject(type) ? ((try? await d.result(for: store)) ?? []) : try await d.result(for: store)
    }

    /// At most four decimals, without padding zeros: values here run from micrograms to steps.
    private static func figure(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        return SheetCell.stored(NSNumber(value: (value * 10_000).rounded() / 10_000)) ?? ""
    }

    /// One row per day and metric with data in [start, end], ordered by day then metric.
    /// shortcut: a day HealthKit refuses (RangeSplit) just has no row and is only asked again
    /// while inside the sync overlap; give it Daily's unread ledger if people report gaps.
    func allDataRows(from start: Date, through end: Date) async throws -> [[String]] {
        let days = DayKey.days(from: start, through: end, calendar: calendar)
        guard let first = days.first, let last = days.last else { return [] }
        /// `id` is what the Row ID is built from, so it must never change for a metric.
        func row(_ key: String, _ id: String, _ cells: [String], name: String? = nil) -> [String] {
            [key, name ?? Self.metricName(id)] + cells + ["\(key) \(id)"]
        }
        func dayKey(_ date: Date) -> String { DayKey.string(for: date, calendar: calendar) }
        var rows: [[String]] = []
        for type in Self.allDataTypes.compactMap({ $0 as? HKQuantityType }) {
            try Task.checkCancellation()
            guard let unit = HealthKitManager.unit(for: type) else { continue }
            let adds = type.aggregationStyle == .cumulative
            let stats = try await collection(type, adds ? .cumulativeSum : [.discreteAverage, .discreteMin, .discreteMax], days)
            for day in days {
                guard let s = stats.statistics(for: day),
                      let value = (adds ? s.sumQuantity() : s.averageQuantity())?.doubleValue(for: unit) else { continue }
                rows.append(row(dayKey(day), type.identifier,
                                [Self.figure(value), unit.unitString, Self.figure(s.minimumQuantity()?.doubleValue(for: unit)),
                                 Self.figure(s.maximumQuantity()?.doubleValue(for: unit))]))
            }
        }

        // Everything that is not a quantity: logged events (symptoms, cycle tracking, heart
        // notifications), ECGs, audiograms, State of Mind. Strict start, so a record on a
        // chunk boundary is counted in exactly one chunk.
        let predicate = HKQuery.predicateForSamples(withStart: first, end: calendar.date(byAdding: .day, value: 1, to: last)!,
                                                    options: .strictStartDate)
        for type in Self.allDataTypes where !(type is HKQuantityType) {
            try Task.checkCancellation()
            for (key, group) in Dictionary(grouping: try await samples(of: type, predicate), by: { dayKey($0.startDate) }) {
                if #available(iOS 18.0, *), case let moods = group.compactMap({ ($0 as? HKStateOfMind)?.valence }), !moods.isEmpty {
                    // Valence runs from -1 (very unpleasant) to 1 (very pleasant).
                    rows.append(row(key, type.identifier, [Self.figure(moods.reduce(0, +) / Double(moods.count)), "valence",
                                                           Self.figure(moods.min()), Self.figure(moods.max())]))
                    continue
                }
                // For a logged event Min and Max are HealthKit's own value codes (a menstrual
                // flow of 2 to 4 is light to heavy); blank for records without one.
                let codes = group.compactMap { ($0 as? HKCategorySample)?.value }
                rows.append(row(key, type.identifier, [String(group.count), "records",
                                                       Self.figure(codes.min().map(Double.init)), Self.figure(codes.max().map(Double.init))]))
                let minutes = group.reduce(0) { $0 + $1.endDate.timeIntervalSince($1.startDate) } / 60
                if minutes >= 1 {
                    rows.append(row(key, type.identifier + " minutes", [Self.figure(minutes), "min", "", ""],
                                    name: Self.metricName(type.identifier) + " Minutes"))
                }
            }
        }

        // Activity ring goals; the rings' own totals are in the Daily tab.
        var from = calendar.dateComponents([.era, .year, .month, .day], from: first)
        var to = calendar.dateComponents([.era, .year, .month, .day], from: last)
        from.calendar = calendar
        to.calendar = calendar
        let rings = HKActivitySummaryQueryDescriptor(predicate: HKQuery.predicate(forActivitySummariesBetweenStart: from, end: to))
        for ring in try await rings.result(for: store) {
            guard let day = calendar.date(from: ring.dateComponents(for: calendar)) else { continue }
            let goals: [(String, Double?, String)] = [
                ("Move Goal", ring.activeEnergyBurnedGoal.doubleValue(for: .kilocalorie()), "kcal"),
                ("Exercise Goal", ring.exerciseTimeGoal?.doubleValue(for: .minute()), "min"),
                ("Stand Goal", ring.standHoursGoal?.doubleValue(for: .count()), "hr")]
            for (name, value, unit) in goals where (value ?? 0) > 0 {
                rows.append(row(dayKey(day), "HKActivitySummary " + name, [Self.figure(value), unit, "", ""], name: name))
            }
        }
        return rows.sorted { ($0[0], $0[1]) < ($1[0], $1[1]) }
    }

    /// Everything Health holds about each workout that started in [start, end): its own
    /// statistics (heart rate, distance, power, cadence, ...), its metadata (indoor, elevation,
    /// weather, ...), time in heart-rate zones, and its laps, segments and activities.
    func workoutDetailRows(from start: Date, to end: Date) async throws -> WorkoutSheetRows {
        let time = DateFormatter()
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "yyyy-MM-dd HH:mm"
        let birth = (try? store.dateOfBirthComponents()).flatMap { calendar.date(from: $0) }
        var out = WorkoutSheetRows()
        for w in try await workouts(from: start, to: end) {
            try Task.checkCancellation()
            let uuid = w.uuid.uuidString
            let lead = [DayKey.string(for: w.startDate, calendar: calendar), time.string(from: w.startDate),
                        SheetCell.text(WorkoutName.display(fromIdentifier: w.workoutActivityType.name))]
            func row(_ id: String, _ cells: [String], name: String? = nil) -> [String] {
                lead + [name ?? Self.metricName(id)] + cells + [uuid, "\(uuid) \(id)"]
            }
            var rows = [row("Duration", [Self.figure(w.duration / 60), "min", "", ""]),
                        row("End", [time.string(from: w.endDate), "", "", ""])]
            for (type, s) in w.allStatistics {
                guard let unit = HealthKitManager.unit(for: type),
                      let value = (s.sumQuantity() ?? s.averageQuantity())?.doubleValue(for: unit) else { continue }
                rows.append(row(type.identifier, [Self.figure(value), unit.unitString,
                                                  Self.figure(s.minimumQuantity()?.doubleValue(for: unit)),
                                                  Self.figure(s.maximumQuantity()?.doubleValue(for: unit))]))
            }
            for (key, value) in w.metadata ?? [:] {
                switch value {
                case let q as HKQuantity:
                    guard let unit = HealthKitManager.fallbackUnits.first(where: { q.is(compatibleWith: $0) }) else { continue }
                    rows.append(row(key, [Self.figure(q.doubleValue(for: unit)), unit.unitString, "", ""]))
                case let n as NSNumber: rows.append(row(key, [Self.figure(n.doubleValue), "", "", ""]))
                case let text as String: rows.append(row(key, [SheetCell.text(text), "", "", ""]))
                case let date as Date: rows.append(row(key, [time.string(from: date), "", "", ""]))
                default: continue
                }
            }

            // Health does not hand out zone times or the person's zone bounds, so they are
            // worked out here the way a Watch sets zones by default: shares of the reserve
            // between resting heart rate and a maximum of 220 minus age. Without a date of
            // birth there is no maximum, and no zone rows.
            let heart = try await readings(HKQuantityType(.heartRate), from: w, unit: HKUnit.count().unitDivided(by: .minute()))
            if let birth, let age = calendar.dateComponents([.year], from: birth, to: w.startDate).year, !heart.isEmpty {
                let resting = await restingHeartRate(before: w.startDate) ?? 0
                for (i, seconds) in WorkoutMath.zoneSeconds(heart, maxHR: Double(220 - age), restingHR: resting).enumerated() {
                    rows.append(row("Heart Rate Zone \(i + 1)", [Self.figure(seconds / 60), "min", "", ""], name: "Heart Rate Zone \(i + 1)"))
                }
            }
            out.details += rows.sorted { $0[3] < $1[3] }

            var parts: [(kind: String, span: DateInterval)] = (w.workoutEvents ?? []).compactMap {
                $0.type == .lap ? ("Lap", $0.dateInterval) : $0.type == .segment ? ("Segment", $0.dateInterval) : nil
            }
            if w.workoutActivities.count > 1 {
                parts += w.workoutActivities.map { ("Activity", DateInterval(start: $0.startDate, end: max($0.startDate, $0.endDate ?? w.endDate))) }
            }
            parts = parts.filter { $0.span.duration > 0 }.sorted { ($0.kind, $0.span.start, $0.span.end) < ($1.kind, $1.span.start, $1.span.end) }
            guard !parts.isEmpty else { continue }
            var distance: [WorkoutMath.Reading] = []
            if let type = w.allStatistics.keys.first(where: { $0.identifier.hasPrefix("HKQuantityTypeIdentifierDistance") }) {
                distance = try await readings(type, from: w, unit: .meter())
            }
            var count: [String: Int] = [:]
            for part in parts {
                let n = (count[part.kind] ?? 0) + 1
                count[part.kind] = n
                let minutes = part.span.duration / 60
                let meters = WorkoutMath.sum(distance, in: part.span)
                let pulse = WorkoutMath.average(heart, in: part.span)
                out.intervals.append(lead + [part.kind, String(n), time.string(from: part.span.start), Self.figure(minutes),
                                             meters > 0 ? Self.figure(meters) : "", meters > 0 ? Self.figure(minutes / (meters / 1000)) : "",
                                             Self.figure(pulse?.average), Self.figure(pulse?.max), uuid, "\(uuid) \(part.kind) \(n)"])
            }
        }
        return out
    }

    /// The latest resting heart rate in the 30 days before `date`, nil when there is none.
    private func restingHeartRate(before date: Date) async -> Double? {
        let month = HKQuery.predicateForSamples(withStart: calendar.date(byAdding: .day, value: -30, to: date)!, end: date)
        let d = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.restingHeartRate), predicate: month)],
                                        sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1)
        return (try? await d.result(for: store))?.first?.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
    }

    /// Workout heart rate tab rows: every heart-rate reading of workouts that started in [start, end).
    func workoutHeartRows(from start: Date, to end: Date) async throws -> [[String]] {
        let time = DateFormatter()
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let bpm = HKUnit.count().unitDivided(by: .minute())
        var rows: [[String]] = []
        for w in try await workouts(from: start, to: end) {
            try Task.checkCancellation()
            let d = HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForObjects(from: w))],
                sortDescriptors: [SortDescriptor(\.startDate)])
            let day = DayKey.string(for: w.startDate, calendar: calendar)
            rows += try await d.result(for: store).map {
                [day, time.string(from: $0.startDate), Self.figure($0.quantity.doubleValue(for: bpm)), w.uuid.uuidString, $0.uuid.uuidString]
            }
        }
        return rows
    }

    /// The samples of one type recorded as part of a workout, oldest first.
    private func readings(_ type: HKQuantityType, from workout: HKWorkout, unit: HKUnit) async throws -> [WorkoutMath.Reading] {
        let d = HKSampleQueryDescriptor(predicates: [.quantitySample(type: type, predicate: HKQuery.predicateForObjects(from: workout))],
                                        sortDescriptors: [SortDescriptor(\.startDate)])
        return try await d.result(for: store).map {
            WorkoutMath.Reading(start: $0.startDate, end: $0.endDate, value: $0.quantity.doubleValue(for: unit))
        }
    }

    /// Workout routes tab rows for workouts that started in [start, end): each route's GPS
    /// points, thinned (WorkoutMath.thin).
    func routeRows(from start: Date, to end: Date) async throws -> [[String]] {
        let time = DateFormatter()
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var rows: [[String]] = []
        for w in try await workouts(from: start, to: end) {
            try Task.checkCancellation()
            let routes = HKSampleQueryDescriptor(
                predicates: [.sample(type: HKSeriesType.workoutRoute(), predicate: HKQuery.predicateForObjects(from: w))],
                sortDescriptors: [SortDescriptor(\.startDate)])
            var points: [CLLocation] = []
            for route in try await routes.result(for: store).compactMap({ $0 as? HKWorkoutRoute }) {
                for try await point in HKWorkoutRouteQueryDescriptor(route).results(for: store) { points.append(point) }
            }
            points.sort { $0.timestamp < $1.timestamp }
            let day = DayKey.string(for: w.startDate, calendar: calendar)
            for (n, i) in WorkoutMath.thin(points.map(\.timestamp)).enumerated() {
                let p = points[i]
                rows.append([day, time.string(from: p.timestamp),
                             String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), p.coordinate.latitude),
                             String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), p.coordinate.longitude),
                             SheetCell.number(p.altitude, decimals: 1), p.speed >= 0 ? SheetCell.number(p.speed, decimals: 2) : "",
                             w.uuid.uuidString, "\(w.uuid.uuidString) \(n)"])
            }
        }
        return rows
    }

    // MARK: Records tab

    /// A type with more records than this per day, on average over the days read, is only
    /// summarised (All data tab): a Watch writes thousands of heart-rate and energy samples a
    /// day, and a spreadsheet holds 10 million cells in all.
    static let recordsPerDay = 24

    /// Every sample type the sheet reads, except the two that already have a tab of records.
    static let recordTypes: [HKSampleType] = allDataTypes.union(readTypes)
        .subtracting([HKCategoryType(.sleepAnalysis), HKWorkoutType.workoutType()]).sorted { $0.identifier < $1.identifier }

    /// One row per record that started in [start, end), for each type sparse enough to list.
    func recordRows(from start: Date, to end: Date) async throws -> [[String]] {
        let time = DateFormatter()
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let limit = max(1, calendar.dateComponents([.day], from: start, to: end).day ?? 1) * Self.recordsPerDay
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        var rows: [[String]] = []
        for type in Self.recordTypes {
            try Task.checkCancellation()
            let found = try await samples(of: type, predicate, limit: limit + 1)
            guard found.count <= limit else { continue }
            rows += found.map { s in
                let (value, unit, facts) = Self.reading(s)
                let metadata = (s.metadata ?? [:]).sorted { $0.key < $1.key }.map { "\(Self.metricName($0.key))=\($0.value)" }
                return [DayKey.string(for: s.startDate, calendar: calendar), time.string(from: s.startDate), time.string(from: s.endDate),
                        Self.metricName(s.sampleType.identifier), value, unit,
                        SheetCell.text(String((facts + metadata).joined(separator: "; ").prefix(1000))),
                        SheetCell.text(s.sourceRevision.source.name), s.uuid.uuidString]
            }
        }
        return rows.sorted { ($0[1], $0[3]) < ($1[1], $1[3]) }
    }

    /// A record's own figure and unit, and the facts about it that are not metadata.
    private static func reading(_ sample: HKSample) -> (value: String, unit: String, facts: [String]) {
        switch sample {
        case let s as HKQuantitySample:
            guard let unit = HealthKitManager.unit(for: s.quantityType) else { return ("", "", ["\(s.quantity)"]) }
            return (figure(s.quantity.doubleValue(for: unit)), unit.unitString, [])
        case let s as HKCategorySample:
            return (String(s.value), "code", [])
        case let s as HKElectrocardiogram:
            let bpm = HKUnit.count().unitDivided(by: .minute())
            return (figure(s.averageHeartRate?.doubleValue(for: bpm)), bpm.unitString,
                    ["classification=\(s.classification.rawValue)", "symptoms=\(s.symptomsStatus.rawValue)",
                     "measurements=\(s.numberOfVoltageMeasurements)"])
        case let s as HKHeartbeatSeriesSample:
            return (String(s.count), "beats", [])
        case let s as HKAudiogramSample:
            guard #available(iOS 18.1, *) else { return (String(s.sensitivityPoints.count), "points", []) }
            return (String(s.sensitivityPoints.count), "points", s.sensitivityPoints.flatMap { point in
                point.tests.map { "\(figure(point.frequency.doubleValue(for: .hertz())))Hz \($0.side == .left ? "left" : "right")=\(figure($0.sensitivity.doubleValue(for: .decibelHearingLevel())))dBHL" }
            })
        case let s as HKVisionPrescription:
            return ("", "", ["type=\(s.prescriptionType.rawValue)", "expires=\(s.expirationDate.map { "\($0)" } ?? "")"])
        default:
            break
        }
        if #available(iOS 26.0, *), let s = sample as? HKMedicationDoseEvent {
            return (figure(s.doseQuantity), s.unit.unitString,
                    ["medication=\(s.medicationConceptIdentifier)", "status=\(s.logStatus.rawValue)",
                     "scheduled=\(figure(s.scheduledDoseQuantity))"])
        }
        if #available(iOS 18.0, *) {
            if let s = sample as? HKStateOfMind {
                return (figure(s.valence), "valence", ["kind=\(s.kind.rawValue)", "labels=\(s.labels.map(\.rawValue))",
                                                       "associations=\(s.associations.map(\.rawValue))"])
            }
            if let s = sample as? HKScoredAssessment { return (String(s.score), "score", []) }
        }
        return ("", "", [])
    }

    /// The Health profile, and the medications the person chose to share. A field the person
    /// has not set, or not allowed, is left out.
    func profileRows() async -> [[String]] {
        var rows = [["Field", "Value"]]
        func add(_ field: String, _ names: [String], _ raw: Int?) {
            if let raw, raw > 0, raw < names.count { rows.append([field, names[raw]]) }
        }
        if let d = try? store.dateOfBirthComponents(), let y = d.year, let m = d.month, let day = d.day {
            rows.append(["Date of birth", String(format: "%04d-%02d-%02d", y, m, day)])
        }
        add("Biological sex", ["", "Female", "Male", "Other"], (try? store.biologicalSex())?.biologicalSex.rawValue)
        add("Blood type", ["", "A+", "A-", "B+", "B-", "AB+", "AB-", "O+", "O-"], (try? store.bloodType())?.bloodType.rawValue)
        add("Skin type (Fitzpatrick)", ["", "I", "II", "III", "IV", "V", "VI"], (try? store.fitzpatrickSkinType())?.skinType.rawValue)
        add("Wheelchair use", ["", "No", "Yes"], (try? store.wheelchairUse())?.wheelchairUse.rawValue)
        add("Move ring counts", ["", "Active energy", "Move time"], (try? store.activityMoveMode())?.activityMoveMode.rawValue)
        if #available(iOS 26.0, *) {
            for m in (try? await HKUserAnnotatedMedicationQueryDescriptor().result(for: store)) ?? [] {
                let name = [m.medication.displayText, m.nickname.map { "(\($0))" }, m.isArchived ? "[archived]" : nil]
                rows.append(["Medication", SheetCell.text(name.compactMap { $0 }.joined(separator: " "))])
                rows.append(["Medication ID", SheetCell.text("\(m.medication.identifier)")])
            }
        }
        return rows
    }

    // MARK: Queries

    /// Daily statistics for `days`, split around days HealthKit refuses (RangeSplit). The
    /// pieces share the same midnight anchor and day boundaries, so each day's value is the
    /// same as an unsplit query's.
    private func collection(_ id: HKQuantityTypeIdentifier, _ options: HKStatisticsOptions,
                            _ days: [Date]) async throws -> DayStatistics {
        assert(Self.readTypes.contains(HKQuantityType(id)), "\(id.rawValue) missing from readTypes")
        return try await collection(HKQuantityType(id), options, days)
    }

    private func collection(_ type: HKQuantityType, _ options: HKStatisticsOptions,
                            _ days: [Date]) async throws -> DayStatistics {
        let outcome = try await RangeSplit.run(days, splittable: HealthKitManager.isRangeRefusal) { piece in
            let end = calendar.date(byAdding: .day, value: 1, to: piece.last!)!
            let predicate = HKQuery.predicateForSamples(withStart: piece[0], end: end)
            let descriptor = HKStatisticsCollectionQueryDescriptor(
                predicate: .quantitySample(type: type, predicate: predicate),
                options: options,
                anchorDate: calendar.startOfDay(for: piece[0]),
                intervalComponents: DateComponents(day: 1))
            return try await descriptor.result(for: store)
        }
        for day in outcome.failedDays {
            let key = DayKey.string(for: day, calendar: calendar)
            Self.logger.error("statistics \(type.identifier, privacy: .public) unreadable for \(key, privacy: .public): left blank")
        }
        return DayStatistics(parts: outcome.parts, failedDays: outcome.failedDays)
    }

    private func workouts(from start: Date, to end: Date) async throws -> [HKWorkout] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let d = HKSampleQueryDescriptor(predicates: [.workout(predicate)],
                                        sortDescriptors: [SortDescriptor(\.startDate)])
        return try await d.result(for: store)
    }

    private func standHours(_ start: Date, _ end: Date) async throws -> [String: Int] {
        assert(Self.readTypes.contains(HKCategoryType(.appleStandHour)), "appleStandHour missing from readTypes")
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let d = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.appleStandHour), predicate: predicate)],
                                        sortDescriptors: [])
        var out: [String: Int] = [:]
        for s in try await d.result(for: store) where s.value == HKCategoryValueAppleStandHour.stood.rawValue {
            out[DayKey.string(for: s.startDate, calendar: calendar), default: 0] += 1
        }
        return out
    }

    private func sleepByDay(_ days: [Date]) async throws -> [String: (asleep: TimeInterval, inBed: TimeInterval)] {
        guard let first = days.first, let last = days.last else { return [:] }
        let span = DateInterval(start: SleepMath.window(for: first, calendar: calendar).start,
                                end: SleepMath.window(for: last, calendar: calendar).end)
        let predicate = HKQuery.predicateForSamples(withStart: span.start, end: span.end)
        let d = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: predicate)],
                                        sortDescriptors: [])
        let samples = try await d.result(for: store)
        let asleepValues = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        let asleep = samples.filter { asleepValues.contains($0.value) }
            .map { DateInterval(start: $0.startDate, end: max($0.startDate, $0.endDate)) }
        // "In bed" covers asleep time too: someone whose tracker records only stages still
        // has an in-bed figure rather than a blank.
        let inBed = asleep + samples.filter { $0.value == HKCategoryValueSleepAnalysis.inBed.rawValue }
            .map { DateInterval(start: $0.startDate, end: max($0.startDate, $0.endDate)) }

        var out: [String: (asleep: TimeInterval, inBed: TimeInterval)] = [:]
        for day in days {
            let window = SleepMath.window(for: day, calendar: calendar)
            let a = SleepMath.unionDuration(asleep, clippedTo: window)
            let b = SleepMath.unionDuration(inBed, clippedTo: window)
            if a > 0 || b > 0 { out[DayKey.string(for: day, calendar: calendar)] = (a, b) }
        }
        return out
    }
}

/// One type's daily statistics, possibly read in pieces, and the days no piece could read.
private struct DayStatistics {
    let parts: [(days: [Date], value: HKStatisticsCollection)]
    let failedDays: [Date]

    func statistics(for day: Date) -> HKStatistics? {
        parts.first { $0.days[0] <= day && day <= $0.days[$0.days.count - 1] }?.value.statistics(for: day)
    }
}
#endif
