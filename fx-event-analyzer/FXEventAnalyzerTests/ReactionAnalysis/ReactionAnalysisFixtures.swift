import Foundation
@testable import FXEventAnalyzer

/// Y1 のテスト用 JSON(インライン)。形は reaction_analysis_api_schema_for_designers.txt の 5 章の例(架空の値)に合わせる。
/// `end_value_pips` と `meta.measure_bases` は Y1 の追加項目(backend 未実装)なので、必要なテストだけが足す。
enum ReactionAnalysisFixtures {
    /// URLSessionAPIClient と同じ日付の読み方。
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(BackendDate.decode)
        return decoder
    }

    static func decode(_ json: String) throws -> ReactionAnalysisResponse {
        try decoder().decode(ReactionAnalysisResponse.self, from: Data(json.utf8))
    }

    static let evidenceJSON = #"""
    {"initial_z":2.8284,"peak_offset_pips":10.0,"worst_pullback_pips":4.0,"worst_pullback_ratio":0.4,"final_offset_pips":6.4,
     "final_retracement_ratio":0.36,"final_offset_in_noise_units":1.6525,"borderline":false}
    """#

    /// 1 つの窓の JSON。`pips` / `label` / `reason` は JSON の断片(文字列は引用符つきで渡す)。
    static func window(
        _ minutes: Int,
        dataStatus: String = "AVAILABLE",
        pips: String = "null",
        endValue: String? = nil,
        status: String,
        label: String = "null",
        reason: String = "null",
        closePrice: String? = nil
    ) -> String {
        var parts = [
            #""minutes":\#(minutes)"#,
            #""data_status":"\#(dataStatus)""#,
            #""pips":\#(pips)"#,
        ]
        if let closePrice { parts.append(#""close_price":\#(closePrice)"#) }
        parts.append(#""high_pips":null,"low_pips":null,"range_pips":null"#)
        if let endValue { parts.append(#""end_value_pips":\#(endValue)"#) }
        parts.append(#""classification_status":"\#(status)""#)
        parts.append(#""label":\#(label)"#)
        parts.append(#""reason":\#(reason)"#)
        parts.append(#""evidence":\#(status == "CLASSIFIED" ? evidenceJSON : "null")"#)
        parts.append(#""overlap":{"has_overlap":false,"items":[]}"#)
        return "{" + parts.joined(separator: ",") + "}"
    }

    /// 通常の窓の並び(1・5 分は参考、15 分 CONTINUATION、30 分 UNDETERMINED/SMALL_INITIAL、60 分 PENDING)。
    static let defaultWindows: String = [
        window(1, pips: "4.0", status: "REFERENCE_ONLY", reason: "\"WINDOW_TOO_SHORT\""),
        window(5, pips: "10.0", status: "REFERENCE_ONLY", reason: "\"WINDOW_EXCLUDED_BY_PARAMS\""),
        window(15, pips: "6.0", status: "CLASSIFIED", label: "\"CONTINUATION\""),
        window(30, pips: "1.5", status: "UNDETERMINED", label: "\"UNDETERMINED\"", reason: "\"SMALL_INITIAL\""),
        window(60, dataStatus: "DATA_PENDING", status: "PENDING"),
    ].joined(separator: ",")

    static let eventJSON = #"""
    {"indicator_id":"00000000-0000-4000-8000-0000000000a1","indicator_code":"EXAMPLE_INDICATOR","name":"Example indicator",
     "country_code":"US","currency_code":"USD","release_datetime":"2030-01-10T13:30:00.000Z","release_datetime_precision":"EXACT"}
    """#

    static func metaJSON(pricePointsIncluded: Bool = false, extra: String = "") -> String {
        #"""
        {"param_set_id":"rx-v1","param_set_status":"PROVISIONAL","params_hash":"sha256:EXAMPLE","classifier_version":"1.0.0",
         "data_source":"example_source","bars_as_of":"2030-01-10T14:30:00.000Z","computed_at":"2030-01-10T16:00:00.000Z",
         "price_points_included":\#(pricePointsIncluded)\#(extra)}
        """#
    }

    /// available:true の応答(使えるペアあり)。`meta` / `windows` / `initialDirection` を差し替えられる。
    static func body(
        meta: String? = nil,
        windows: String = defaultWindows,
        initialDirection: String = "UP",
        reference: String = #"{"pre_release_bar_closed_at":"2030-01-10T13:30:00.000Z"}"#
    ) -> String {
        #"""
        {"event_id":"00000000-0000-4000-8000-000000000001","available":true,"required_entitlement":null,
         "event":\#(eventJSON),
         "fx_pair":{"fx_pair_id":"00000000-0000-4000-8000-0000000000b1","symbol":"USDJPY","pip_size":0.01},
         "selectable_pairs":[{"fx_pair_id":"00000000-0000-4000-8000-0000000000b1","symbol":"USDJPY","is_default":true},
                             {"fx_pair_id":"00000000-0000-4000-8000-0000000000b2","symbol":"EURUSD","is_default":false}],
         "market_event":{"group_key":"example_provider|2030-01-10T13:30:00.000Z","independent_market_events":1,"indicator_count":2,
                         "co_released_indicators":[{"indicator_id":"00000000-0000-4000-8000-0000000000a2","indicator_code":"EXAMPLE_INDICATOR_2"}],"label_shared":true},
         "meta":\#(meta ?? metaJSON()),
         "dst_mismatch_caution":{"active":false},
         "reference":\#(reference),
         "baseline":{"kind":"MAX_OWN_TYPICAL_NY","source":"MAX_OWN_TYPICAL","sigma_pips":1.0,"sigma_own_pips":1.0,"sigma_typical_pips":1.0,
                     "typical_session_count":10,"clock_mismatch_sessions":0,"pre_window_overlaps":[]},
         "initial":{"window_minutes":2,"signed_pips":4.0,"direction":"\#(initialDirection)","z0":2.8284},
         "windows":[\#(windows)],
         "history":{"windows":[{"minutes":15,"status":"INSUFFICIENT_SAMPLE","sample_count":4,"min_required":3,"max_samples":10,
           "determined_count":2,"undetermined_count":2,"undetermined_by_reason":{"NO_PRICE_DATA":1,"SMALL_INITIAL":1},"overlap_count":0,
           "class_counts":{"CONTINUATION":1,"PULLBACK":1,"FULL_RETRACE":0,"REVERSAL":0},"shares":null,"dominant_label":null,
           "samples":[{"event_id":"00000000-0000-4000-8000-0000000000d1","release_datetime":"2029-12-06T13:30:00.000Z","label":"CONTINUATION","reason":null,"has_overlap":false}]}]}}
        """#
    }

    /// Y1 の基準の識別子つきの meta(既知の基準名)。
    static let knownBases = #","measure_bases":{"pips":"LAST_CLOSE_MINUS_P0","end_value_pips":"MEDIAN_OF_LAST_3_CLOSES_MINUS_P0"}"#

    /// VIEW_ADVANCED_STATS が無い(200 available:false)。
    static let unavailable = #"""
    {"event_id":"00000000-0000-4000-8000-000000000001","available":false,"required_entitlement":"VIEW_ADVANCED_STATS","event":null,"fx_pair":null,
     "selectable_pairs":[],"market_event":null,"meta":null,"dst_mismatch_caution":null,"reference":null,"baseline":null,"initial":null,
     "windows":[],"history":null}
    """#

    /// 使えるペアが 1 つも無い 200(fx_pair が null、windows と history.windows は空)。
    static let noPair = #"""
    {"event_id":"00000000-0000-4000-8000-000000000001","available":true,"required_entitlement":null,"event":\#(eventJSON),"fx_pair":null,
     "selectable_pairs":[],"market_event":{"group_key":null,"independent_market_events":1,"indicator_count":1,"co_released_indicators":[],"label_shared":false},
     "meta":\#(metaJSON()),"dst_mismatch_caution":{"active":false},"reference":null,"baseline":null,"initial":null,"windows":[],"history":{"windows":[]}}
    """#
}
