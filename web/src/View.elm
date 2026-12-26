module View exposing (view, ViewModel)

import Array
import File
import Graph
import Html
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode
import Msg exposing (Msg(..), SaveDialog)
import PrintGraph
import RateLine
import Types exposing (Connection(..), EndReason(..), Measurement, Orientation(..), Phase(..), PrintPosition(..), RateLine, Settings, Warning)


type alias ViewModel =
    { title : String
    , connection : Connection
    , measurement : Measurement
    , settings : Settings
    , rateLines : List RateLine
    , selectedRateLineId : Maybe Int
    , saveDialog : Maybe SaveDialog
    , captureBytes : Int
    , captureFull : Bool
    , notice : Maybe String
    , finishNotice : Maybe String
    , stale : Bool
    , playing : Bool
    , serialSupported : Bool
    , errors : List String
    , noBeats : Bool
    , elapsedSeconds : Maybe Int
    , previewLine : Maybe RateLine
    , warnings : List Warning
    }


view : ViewModel -> Html.Html Msg
view model =
    Html.div [ Attr.class "app-root min-h-screen bg-gray-100 text-gray-900" ]
        [ headerView model
        , Html.main_
            [ Attr.class "screen-only flex flex-col gap-4 p-4 md:flex-row" ]
            [ Html.div [ Attr.class "min-w-0 flex-1 space-y-3" ]
                (saveDialogView model.saveDialog
                    ++ [ statusView model
                       , phaseMessageView model
                       , instructionsOrGraph model
                       , armedWithGraphView model
                       , noticeView model.notice
                       , finishNoticeView model.finishNotice
                       , warningView model.warnings
                       , errorView model.errors
                       ]
                )
            , sidebar model
            ]
        , printArea model
        ]


headerView : ViewModel -> Html.Html Msg
headerView model =
    Html.header
        [ Attr.class "screen-only flex flex-wrap items-center gap-3 bg-white px-4 py-3 shadow" ]
        [ Html.h1 [ Attr.class "text-xl font-bold" ] [ Html.text "Time Grapher" ]
        , Html.span [ Attr.class "rounded px-2 py-1 text-sm font-medium", Attr.attribute "aria-live" "polite" ] [ Html.text (connectionText model.connection) ]
        , Html.div [ Attr.class "flex flex-wrap gap-2" ]
            [ connectionButton model
            , waitButton model
            , Html.button
                [ Attr.type_ "button"
                , Attr.class btnClass
                , Events.onClick ResetPressed
                ]
                [ Html.text "リセット" ]
            ]
        , Html.div [ Attr.class "ml-auto flex gap-2" ]
            [ noRowsButton "保存" (Array.isEmpty model.measurement.rows) SavePressed
            , noRowsButton "コピー" (Array.isEmpty model.measurement.rows) CopyPressed
            , noRowsButton "印刷" (Array.isEmpty model.measurement.rows) PrintPressed
            ]
        ]


connectionButton : ViewModel -> Html.Html Msg
connectionButton model =
    let
        connected =
            model.connection == Connected

        disabled =
            model.playing
                || model.connection == Unsupported
                || model.connection == Connecting
                || model.connection == Disconnecting

        label =
            case model.connection of
                Connected ->
                    "切断"

                Connecting ->
                    "接続中…"

                Disconnecting ->
                    "切断中…"

                _ ->
                    "接続"
    in
    Html.button
        [ Attr.type_ "button"
        , Attr.class btnClass
        , Attr.disabled disabled
        , Events.onClick
            (if connected then
                DisconnectPressed

             else
                ConnectPressed
            )
        ]
        [ Html.text label ]


waitButton : ViewModel -> Html.Html Msg
waitButton model =
    let
        label =
            case model.measurement.phase of
                Armed ->
                    "待機を解除"

                Measuring ->
                    "測定を終了"

                _ ->
                    "測定待機"

        disabled =
            model.playing
                || model.connection == Unsupported
                || model.connection == Connecting
                || model.connection == Disconnecting

        class =
            if model.measurement.phase == Measuring then
                "rounded bg-red-700 px-4 py-2 font-bold text-white hover:bg-red-800 disabled:opacity-50"

            else
                "rounded bg-blue-700 px-4 py-2 font-bold text-white hover:bg-blue-800 disabled:opacity-50"
    in
    Html.button
        [ Attr.type_ "button"
        , Attr.class class
        , Attr.disabled disabled
        , Events.onClick WaitPressed
        ]
        [ Html.text label ]


noRowsButton : String -> Bool -> Msg -> Html.Html Msg
noRowsButton label disabled msg =
    Html.button
        [ Attr.type_ "button"
        , Attr.class btnClass
        , Attr.disabled disabled
        , Events.onClick msg
        ]
        [ Html.text label ]


statusView : ViewModel -> Html.Html Msg
statusView model =
    Html.div [ Attr.class "flex flex-wrap items-center gap-3" ]
        [ Html.span [ Attr.id "phase-status", Attr.class "font-medium", Attr.attribute "aria-live" "polite" ]
            [ Html.text (phaseText model.measurement.phase) ]
        , case model.elapsedSeconds of
            Just seconds ->
                Html.span [ Attr.id "elapsed-status", Attr.class "text-gray-700", Attr.attribute "aria-live" "polite" ]
                    [ Html.text ("経過時間 " ++ formatElapsed seconds) ]

            Nothing ->
                Html.text ""
        , Html.span [ Attr.id "point-count", Attr.class "text-gray-700", Attr.attribute "aria-hidden" "true" ]
            [ Html.text (formatPointCount (Array.length model.measurement.rows) ++ " / 3,000 打点") ]
        , if model.stale then
            Html.span [ Attr.id "stale-warning", Attr.class "font-medium text-red-700", Attr.attribute "aria-live" "polite" ]
                [ Html.text "データが届いていません。時計が外れていないか確認してください" ]

          else
            Html.text ""
        ]


phaseMessageView : ViewModel -> Html.Html Msg
phaseMessageView model =
    let
        noBeatsMessage =
            if model.noBeats then
                [ Html.p [ Attr.id "no-beats-message", Attr.class "rounded border border-red-300 bg-red-50 px-3 py-2 font-medium text-red-800" ]
                    [ Html.text "時計の音を検出できませんでした。時計の位置と感度つまみを確認してください" ]
                ]

            else
                []

        timeoutMessage =
            case model.measurement.phase of
                Ended TimedOut ->
                    [ Html.p [ Attr.id "timeout-message", Attr.class "rounded border border-amber-300 bg-amber-50 px-3 py-2 text-amber-900" ]
                        [ Html.text "最大測定時間を超えたため、測定を終了しました。WT-2000が測定中の場合は、緑ボタンと青ボタンを同時に押して停止してください。" ]
                    ]

                _ ->
                    []
    in
    Html.div [ Attr.class "space-y-2" ] (noBeatsMessage ++ timeoutMessage)


instructionsOrGraph : ViewModel -> Html.Html Msg
instructionsOrGraph model =
    if Array.isEmpty model.measurement.rows then
        Html.div [ Attr.id "instructions", Attr.class "rounded border bg-white p-6" ]
            [ if model.serialSupported then
                Html.p []
                    [ Html.text "1. 時計をWT-2000にセットする 2.［測定待機］を押す（初回はポートを選ぶ）3. WT-2000で『タイムグラフ』を選び、赤ボタンを押す" ]

              else
                Html.div [ Attr.class "space-y-2" ]
                    [ Html.p [ Attr.id "unsupported-message", Attr.class "font-medium text-red-800" ]
                        [ Html.text "このブラウザは機器との接続に対応していません。PC版のChromeまたはEdgeで開いてください。" ]
                    , Html.p []
                        [ Html.text "1. 時計をWT-2000にセットする 2.［測定待機］を押す（初回はポートを選ぶ）3. WT-2000で『タイムグラフ』を選び、赤ボタンを押す" ]
                    , Html.p [ Attr.class "text-sm text-gray-700" ]
                        [ Html.text "生データの再生、表示、保存は使えます。" ]
                    ]
            ]

    else
        Html.div
            [ Attr.id "graph-scroll"
            , Attr.class "overflow-auto rounded border bg-white"
            , Attr.style "max-height" "80vh"
            ]
            [ Html.div [ Attr.class "relative inline-block" ]
                [ Graph.view
                    model.title
                    model.settings
                    model.measurement
                    model.rateLines
                    model.selectedRateLineId
                    model.previewLine
                , Html.div
                    [ Attr.id "graph-overlay"
                    , Attr.class "absolute inset-0"
                    , Attr.style "cursor" "crosshair"
                    , Attr.style "touch-action" "none"
                    , Events.on "pointerdown" (pointerDecoder PointerDown)
                    , Events.on "pointermove" (pointerDecoder PointerMove)
                    , Events.on "pointerup" (Json.Decode.succeed PointerUp)
                    , Events.on "pointercancel" (Json.Decode.succeed PointerUp)
                    ]
                    []
                ]
            ]


pointerDecoder : (Float -> Float -> Msg) -> Json.Decode.Decoder Msg
pointerDecoder construct =
    Json.Decode.map2 construct
        (Json.Decode.field "offsetX" Json.Decode.float)
        (Json.Decode.field "offsetY" Json.Decode.float)


armedWithGraphView : ViewModel -> Html.Html Msg
armedWithGraphView model =
    if model.measurement.phase == Armed && not (Array.isEmpty model.measurement.rows) then
        Html.p [ Attr.class "text-sm text-gray-700" ]
            [ Html.text "測定が始まると、表示中のグラフは消えます" ]

    else
        Html.text ""


noticeView : Maybe String -> Html.Html Msg
noticeView maybeNotice =
    case maybeNotice of
        Just notice ->
            Html.div [ Attr.id "notice", Attr.class "rounded bg-blue-50 px-3 py-2", Attr.attribute "role" "status" ]
                [ Html.span [] [ Html.text notice ]
                , Html.button
                    [ Attr.type_ "button"
                    , Attr.class "ml-2 underline"
                    , Events.onClick DismissNotice
                    ]
                    [ Html.text "閉じる" ]
                ]

        Nothing ->
            Html.text ""


finishNoticeView : Maybe String -> Html.Html Msg
finishNoticeView maybeNotice =
    case maybeNotice of
        Just notice ->
            Html.div [ Attr.id "finish-notice", Attr.class "rounded border border-green-300 bg-green-50 px-3 py-2 font-medium text-green-900", Attr.attribute "role" "status" ]
                [ Html.text notice ]

        Nothing ->
            Html.text ""


warningView : List Warning -> Html.Html Msg
warningView warnings =
    if List.isEmpty warnings then
        Html.text ""

    else
        let
            total =
                List.sum (List.map .count warnings)
        in
        Html.details [ Attr.class "rounded border bg-white px-3 py-2" ]
            [ Html.summary [] [ Html.text ("警告 (" ++ String.fromInt total ++ "件)") ]
            , Html.ul [ Attr.class "mt-2 space-y-1" ]
                (List.map
                    (\w ->
                        Html.li []
                            [ Html.text (Graph.errorText w.code ++ " ×" ++ String.fromInt w.count) ]
                    )
                    warnings
                )
            ]


errorView : List String -> Html.Html Msg
errorView errors =
    if List.isEmpty errors then
        Html.text ""

    else
        Html.ul [ Attr.id "errors", Attr.class "space-y-1 text-red-800", Attr.attribute "role" "alert" ]
            (List.map (\e -> Html.li [] [ Html.text (Graph.errorText e) ]) errors)


saveDialogView : Maybe SaveDialog -> List (Html.Html Msg)
saveDialogView dialog =
    case dialog of
        Just d ->
            [ Html.div [ Attr.class "rounded border border-blue-300 bg-blue-50 p-3" ]
                [ Html.h2 [ Attr.class "text-sm font-medium" ] [ Html.text "保存" ]
                , Html.div [ Attr.class "mt-2 flex flex-wrap items-center gap-2" ]
                    [ Html.label [ Attr.class "sr-only", Attr.for "save-filename" ] [ Html.text "ファイル名" ]
                    , Html.input
                        [ Attr.id "save-filename"
                        , Attr.type_ "text"
                        , Attr.value d.filename
                        , Attr.class "w-64 rounded border px-2 py-1"
                        , Attr.autofocus True
                        , Events.onInput SaveFilenameChanged
                        , Events.on "keydown" saveKeyDecoder
                        ]
                        []
                    , Html.span [ Attr.class "text-gray-700" ] [ Html.text ".png" ]
                    , Html.button [ Attr.type_ "button", Attr.class btnClass, Events.onClick SaveDialogConfirmed ] [ Html.text "ダウンロード" ]
                    , Html.button [ Attr.id "save-cancel", Attr.type_ "button", Attr.class btnClass, Events.onClick SaveDialogCancelled ] [ Html.text "キャンセル" ]
                    ]
                ]
            ]

        Nothing ->
            []


saveKeyDecoder : Json.Decode.Decoder Msg
saveKeyDecoder =
    Json.Decode.map3
        (\key composing keyCode ->
            if composing || keyCode == 229 then
                NoOp

            else if key == "Enter" then
                SaveDialogConfirmed

            else if key == "Escape" then
                SaveDialogCancelled

            else
                NoOp
        )
        (Json.Decode.field "key" Json.Decode.string)
        (Json.Decode.oneOf [ Json.Decode.field "isComposing" Json.Decode.bool, Json.Decode.succeed False ])
        (Json.Decode.oneOf [ Json.Decode.field "keyCode" Json.Decode.int, Json.Decode.succeed 0 ])


sidebar : ViewModel -> Html.Html Msg
sidebar model =
    Html.aside [ Attr.class "screen-only w-full shrink-0 space-y-4 rounded border bg-white p-4 md:w-72" ]
        [ Html.label [ Attr.class "block" ]
            [ Html.span [ Attr.class "block text-sm font-medium" ] [ Html.text "タイトル" ]
            , Html.input
                [ Attr.type_ "text"
                , Attr.value model.title
                , Attr.class "mt-1 w-full rounded border px-2 py-1"
                , Events.onInput TitleChanged
                ]
                []
            ]
        , Html.fieldset []
            [ Html.legend [ Attr.class "text-sm font-medium" ] [ Html.text "向き" ]
            , Html.label [ Attr.class "mr-3" ]
                [ Html.input
                    [ Attr.type_ "radio"
                    , Attr.name "orientation"
                    , Attr.checked (model.settings.orientation == Horizontal)
                    , Events.onCheck (\_ -> SetOrientation Horizontal)
                    ]
                    []
                , Html.text "横"
                ]
            , Html.label []
                [ Html.input
                    [ Attr.type_ "radio"
                    , Attr.name "orientation"
                    , Attr.checked (model.settings.orientation == Vertical)
                    , Events.onCheck (\_ -> SetOrientation Vertical)
                    ]
                    []
                , Html.text "縦"
                ]
            ]
        , Html.fieldset []
            [ Html.legend [ Attr.class "text-sm font-medium" ] [ Html.text "倍率" ]
            , Html.div [ Attr.class "flex gap-3" ]
                [ radioLabel "scale" (model.settings.scale == 0.5) (SetScale 0.5) "50"
                , radioLabel "scale" (model.settings.scale == 0.7) (SetScale 0.7) "70"
                , radioLabel "scale" (model.settings.scale == 1.0) (SetScale 1.0) "100"
                ]
            ]
        , checkLabel "目盛り" model.settings.showTicks ToggleShowTicks
        , checkLabel "自動スクロール" model.settings.autoScroll ToggleAutoScroll
        , checkLabel "測定線を表示" model.settings.showRateLines ToggleShowRateLines
        , checkLabel "終了を通知" model.settings.notifyFinish ToggleNotifyFinish
        , checkLabel "自動接続" model.settings.autoConnect ToggleAutoConnect
        , Html.label [ Attr.class "block" ]
            [ Html.span [ Attr.class "block text-sm font-medium" ] [ Html.text "印刷位置" ]
            , Html.select
                [ Attr.class "mt-1 w-full rounded border bg-white px-2 py-1"
                , Events.onInput (\v -> SetPrintPosition (printPositionFromString v))
                ]
                [ Html.option [ Attr.value "left", Attr.selected (model.settings.printPosition == LeftOrTop) ] [ Html.text "左または上" ]
                , Html.option [ Attr.value "center", Attr.selected (model.settings.printPosition == Center) ] [ Html.text "中央" ]
                , Html.option [ Attr.value "right", Attr.selected (model.settings.printPosition == RightOrBottom) ] [ Html.text "右または下" ]
                ]
            ]
        , rateLineView model.rateLines
        , captureView model
        ]


radioLabel : String -> Bool -> Msg -> String -> Html.Html Msg
radioLabel name checked msg label =
    Html.label [ Attr.class "mr-3" ]
        [ Html.input
            [ Attr.type_ "radio"
            , Attr.name name
            , Attr.checked checked
            , Events.onCheck (\_ -> msg)
            ]
            []
        , Html.text label
        ]


checkLabel : String -> Bool -> Msg -> Html.Html Msg
checkLabel label value msg =
    Html.label [ Attr.class "flex items-center gap-2" ]
        [ Html.input
            [ Attr.type_ "checkbox"
            , Attr.checked value
            , Events.onCheck (\_ -> msg)
            ]
            []
        , Html.text label
        ]


rateLineView : List RateLine -> Html.Html Msg
rateLineView lines =
    Html.div []
        [ Html.h2 [ Attr.class "text-sm font-medium" ] [ Html.text "測定線" ]
        , Html.ul [ Attr.class "mt-1 space-y-1" ]
            (List.indexedMap
                (\i line ->
                    Html.li [ Attr.class "flex items-center gap-2" ]
                        [ Html.span [] [ Html.text (String.fromInt (i + 1) ++ "  " ++ RateLine.label line) ]
                        , Html.button
                            [ Attr.type_ "button"
                            , Attr.class "text-sm text-blue-800 underline"
                            , Events.onClick (DeleteRateLine line.id)
                            ]
                            [ Html.text "削除" ]
                        ]
                )
                lines
            )
        , Html.button
            [ Attr.type_ "button"
            , Attr.class "mt-1 text-sm text-blue-800 underline disabled:opacity-50"
            , Attr.disabled (List.isEmpty lines)
            , Events.onClick DeleteAllRateLines
            ]
            [ Html.text "すべて削除" ]
        ]


captureView : ViewModel -> Html.Html Msg
captureView model =
    let
        replayAllowed =
            not model.playing
                && (model.connection == Disconnected || model.connection == Unsupported)
    in
    Html.details [ Attr.class "rounded border px-3 py-2" ]
        [ Html.summary [] [ Html.text "生データ" ]
        , Html.div [ Attr.class "mt-2 space-y-2 text-sm" ]
            [ Html.p []
                [ Html.text
                    (String.fromInt model.captureBytes
                        ++ " バイト"
                        ++ (if model.captureFull then
                                "（上限）"

                            else
                                ""
                           )
                    )
                ]
            , Html.div [ Attr.class "flex gap-2" ]
                [ Html.button [ Attr.type_ "button", Attr.class btnClass, Events.onClick SaveCapturePressed ] [ Html.text "保存" ]
                , Html.button [ Attr.type_ "button", Attr.class btnClass, Events.onClick ClearCapturePressed ] [ Html.text "消去" ]
                ]
            , Html.label [ Attr.class "block" ]
                [ Html.span [] [ Html.text "再生: " ]
                , Html.input
                    [ Attr.type_ "file"
                    , Attr.accept ".bin"
                    , Attr.disabled (not replayAllowed)
                    , Events.on "change"
                        (Json.Decode.map
                            (\f -> CaptureFileSelected (Array.fromList [ f ]))
                            (Json.Decode.field "target" (Json.Decode.field "files" (Json.Decode.index 0 File.decoder)))
                        )
                    ]
                    []
                ]
            , if model.playing then
                Html.p [ Attr.class "text-gray-700" ] [ Html.text "再生中…" ]

              else
                Html.text ""
            , Html.p [ Attr.class "text-xs text-gray-700" ] [ Html.text "再生は切断中のみ。" ]
            ]
        ]


printArea : ViewModel -> Html.Html Msg
printArea model =
    Html.div
        [ Attr.id "print-area"
        , Attr.class ("print-only " ++ printClass model.settings)
        ]
        [ Graph.exportView model.title model.settings model.measurement model.rateLines
        , PrintGraph.view model.title model.settings model.measurement model.rateLines
        ]


printClass : Settings -> String
printClass settings =
    let
        orientationClass =
            case settings.orientation of
                Vertical ->
                    "print-vertical"

                Horizontal ->
                    "print-horizontal"

        positionClass =
            case settings.printPosition of
                LeftOrTop ->
                    "print-left"

                Center ->
                    "print-center"

                RightOrBottom ->
                    "print-right"
    in
    orientationClass ++ " " ++ positionClass


printPositionFromString : String -> PrintPosition
printPositionFromString s =
    case s of
        "left" ->
            LeftOrTop

        "right" ->
            RightOrBottom

        _ ->
            Center


connectionText : Connection -> String
connectionText c =
    case c of
        Unsupported ->
            "未対応"

        Disconnected ->
            "未接続"

        Connecting ->
            "接続中…"

        Connected ->
            "● 接続中"

        Disconnecting ->
            "切断中…"


phaseText : Phase -> String
phaseText phase =
    case phase of
        Idle ->
            "待機していません"

        Armed ->
            "測定待機中 – WT-2000の赤ボタンを押してください"

        Measuring ->
            "測定中"

        Ended Completed ->
            "測定終了"

        Ended StoppedEarly ->
            "途中終了"

        Ended StoppedInApp ->
            "アプリで終了"

        Ended TimedOut ->
            "時間切れ"

        Ended ConnectionLost ->
            "切断により中断"

        Ended ReplayEnded ->
            "再生終了"


formatElapsed : Int -> String
formatElapsed seconds =
    String.fromInt (seconds // 60) ++ ":" ++ String.padLeft 2 '0' (String.fromInt (modBy 60 seconds))


formatPointCount : Int -> String
formatPointCount rows =
    formatWithCommas (rows * 8)


formatWithCommas : Int -> String
formatWithCommas n =
    if n < 1000 then
        String.fromInt n

    else
        formatWithCommas (n // 1000) ++ "," ++ String.padLeft 3 '0' (String.fromInt (modBy 1000 n))


btnClass : String
btnClass =
    "rounded border bg-white px-3 py-1 hover:bg-gray-50 disabled:opacity-50"
