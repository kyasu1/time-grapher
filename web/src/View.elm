module View exposing (view, ViewModel)

import Array
import ConnectionChoice
import File
import Graph
import Html
import Html.Attributes as Attr
import Html.Events as Events
import Instrument
import Json.Decode
import Msg exposing (ConnectDialog, Msg(..), SaveDialog)
import PrintGraph
import RateLine
import Svg
import Svg.Attributes as A
import Types exposing (Connection(..), ConnectionSource(..), EndReason(..), Measurement, Orientation(..), Phase(..), PrintPosition(..), RateLine, Settings, Warning)


type alias ViewModel =
    { title : String
    , connection : Connection
    , activeSource : Maybe ConnectionSource
    , environment : ConnectionChoice.Environment
    , copySupported : Bool
    , connectDialog : Maybe ConnectDialog
    , measurement : Measurement
    , graphMeasurement : Measurement
    , sevenBeat : { checked : Bool, enabled : Bool }
    , replay : Maybe { index : Int, count : Int, enabled : Bool }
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
    , canRecover : Bool
    }


view : ViewModel -> Html.Html Msg
view model =
    Html.div [ Attr.class "app-root" ]
        [ Html.div [ Attr.class "screen-only" ]
            [ headerView model
            , connectDialogView model
            , runBandView model
            , progressView model
            , noticesView model
            , toolsView model
            , stageView model
            ]
        , printArea model
        ]


headerView : ViewModel -> Html.Html Msg
headerView model =
    Html.header [ Attr.class "top" ]
        [ Html.h1 [] [ Html.text "Time Grapher" ]
        , connectionView model
        , Html.div [ Attr.class "out" ]
            [ noRowsButton "保存" (Array.isEmpty model.measurement.rows) SavePressed
            , copyButton model
            , noRowsButton "印刷" (Array.isEmpty model.measurement.rows) PrintPressed
            ]
        ]


copyButton : ViewModel -> Html.Html Msg
copyButton model =
    let
        disabled =
            Array.isEmpty model.measurement.rows || not model.copySupported

        attrs =
            [ Attr.type_ "button"
            , Attr.class "out-btn"
            , Attr.disabled disabled
            , Events.onClick CopyPressed
            ]
                ++ (if model.copySupported then
                        []

                    else
                        [ Attr.title "HTTP接続ではコピーを使えません。［保存］をお使いください。"
                        , Attr.attribute "aria-describedby" "copy-note"
                        ]
                   )
    in
    Html.button attrs [ Html.text "コピー" ]


connectionView : ViewModel -> Html.Html Msg
connectionView model =
    let
        lost =
            model.connection == Disconnected && List.member "port-lost" model.errors

        key =
            connectionKey model.connection lost

        label =
            connectionLabel model.connection lost

        source =
            shownSource model

        action =
            case model.connection of
                Connected ->
                    Just ( "切断", DisconnectPressed )

                Reconnecting ->
                    Just ( "切断", DisconnectPressed )

                Disconnected ->
                    Just ( "接続", ConnectPressed )

                _ ->
                    Nothing
    in
    Html.div
        [ Attr.id "connection"
        , Attr.class "conn"
        , Attr.attribute "data-connection" key
        , Attr.attribute "data-source" (sourceKey source)
        ]
        ([ Html.span
            [ Attr.class "conn-state"
            , Attr.attribute "role" "status"
            , Attr.attribute "aria-live" "polite"
            ]
            (stateContent model key label source)
         , case action of
            Just ( text, msg ) ->
                Html.button
                    [ Attr.type_ "button"
                    , Attr.disabled model.playing
                    , Events.onClick msg
                    ]
                    [ Html.text text ]

            Nothing ->
                Html.text ""
         ]
            ++ changeSourceViews model
        )


shownSource : ViewModel -> Maybe ConnectionSource
shownSource model =
    if model.connection == Unsupported then
        Nothing

    else if model.connection == Disconnected then
        ConnectionChoice.effectiveSource model.environment model.settings

    else
        model.activeSource


sourceKey : Maybe ConnectionSource -> String
sourceKey source =
    case source of
        Just Usb ->
            "usb"

        Just Server ->
            "server"

        Nothing ->
            "none"


sourceLabel : ConnectionSource -> String
sourceLabel source =
    case source of
        Usb ->
            "USB"

        Server ->
            "サーバー"


addressText : ViewModel -> String
addressText model =
    ConnectionChoice.effectiveAddress model.environment model.settings


stateContent : ViewModel -> String -> String -> Maybe ConnectionSource -> List (Html.Html Msg)
stateContent model key label source =
    case source of
        Nothing ->
            if model.connection == Unsupported then
                [ Html.span [ Attr.class "conn-icon" ] [ connectionIcon key ]
                , Html.span [ Attr.class "conn-label" ] [ Html.text label ]
                ]

            else
                [ Html.span [ Attr.class "conn-label" ] [ Html.text "接続先は未選択" ] ]

        Just s ->
            [ Html.span [ Attr.class "conn-source" ]
                [ sourceIcon s
                , Html.span [] [ Html.text (sourceLabel s) ]
                ]
            , Html.span [ Attr.class "sr-only" ] [ Html.text "、" ]
            , Html.span [ Attr.class "conn-icon" ] [ connectionIcon key ]
            , Html.span [ Attr.class "conn-label" ] [ Html.text label ]
            ]
                ++ (case s of
                        Server ->
                            [ Html.span [ Attr.class "conn-address" ] [ Html.text (addressText model) ] ]

                        Usb ->
                            []
                   )


sourceIcon : ConnectionSource -> Html.Html Msg
sourceIcon source =
    let
        svg attrs children =
            Svg.svg
                ([ A.viewBox "0 0 16 16"
                 , Attr.attribute "aria-hidden" "true"
                 ]
                    ++ attrs
                )
                children
    in
    case source of
        Usb ->
            svg []
                [ Svg.path
                    [ A.d "M5 6V3M11 6V3M4 6h8v4.5A2.5 2.5 0 0 1 9.5 13h-3A2.5 2.5 0 0 1 4 10.5z"
                    , A.fill "none"
                    , A.stroke "currentColor"
                    , A.strokeWidth "1.6"
                    ]
                    []
                ]

        Server ->
            svg []
                [ Svg.path
                    [ A.d "M3 4a1 1 0 0 1 1-1h8a1 1 0 0 1 1 1v2a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1zM3 10a1 1 0 0 1 1-1h8a1 1 0 0 1 1 1v2a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1z"
                    , A.fill "none"
                    , A.stroke "currentColor"
                    , A.strokeWidth "1.6"
                    ]
                    []
                ]


changeSourceViews : ViewModel -> List (Html.Html Msg)
changeSourceViews model =
    if model.connection == Unsupported || shownSource model == Nothing then
        []

    else
        let
            connecting =
                model.connection /= Disconnected

            disabled =
                model.playing || connecting

            hint =
                "切断すると変更できます"

            attrs =
                [ Attr.id "change-source"
                , Attr.type_ "button"
                , Attr.class "plain"
                , Attr.disabled disabled
                , Events.onClick ChangeSourcePressed
                ]
                    ++ (if connecting then
                            [ Attr.attribute "title" hint
                            , Attr.attribute "aria-describedby" "change-source-hint"
                            ]
                        else
                            []
                       )
        in
        [ Html.button attrs [ Html.text "接続先を変更" ] ]
            ++ (if connecting then
                    [ Html.span
                        [ Attr.id "change-source-hint"
                        , Attr.class "sr-only"
                        ]
                        [ Html.text hint ]
                    ]

                else
                    []
               )


connectDialogView : ViewModel -> Html.Html Msg
connectDialogView model =
    case model.connectDialog of
        Nothing ->
            Html.text ""

        Just dialog ->
            let
                usbUsable =
                    ConnectionChoice.usable model.environment Usb

                serverUsable =
                    ConnectionChoice.usable model.environment Server

                usbReason =
                    "この開き方ではUSBを使えません。PCの localhost で、ChromeまたはEdgeを使って開いてください。"

                serverReason =
                    "HTTPSで開いた画面からは、サーバーに接続できません。"

                confirmLabel =
                    if dialog.thenArm then
                        "接続して待機"

                    else
                        "接続"

                dialogError =
                    case dialog.error of
                        Just message ->
                            [ Html.span
                                [ Attr.id "connect-error"
                                , Attr.class "connect-error"
                                , Attr.attribute "role" "alert"
                                ]
                                [ Html.text message ]
                            ]

                        Nothing ->
                            []
            in
            Html.div
                [ Attr.id "connect-dialog"
                , Attr.class "connect-dialog"
                , Attr.attribute "role" "dialog"
                , Attr.attribute "aria-modal" "true"
                , Attr.attribute "aria-labelledby" "connect-dialog-title"
                ]
                [ Html.div [ Attr.class "connect-dialog-body" ]
                    ([ Html.h2 [ Attr.id "connect-dialog-title" ] [ Html.text "接続先を選んでください" ]
                     , Html.div [ Attr.class "connect-options" ]
                        [ connectOption "usb" "USB" "このPCにつないだWT-2000" (dialog.source == Usb) usbUsable usbReason Usb
                        , connectOption "server" "サーバー" "LANの中継サーバー" (dialog.source == Server) serverUsable serverReason Server
                        ]
                     , Html.div [ Attr.class "connect-address-row" ]
                        [ Html.label [ Attr.for "server-address" ] [ Html.text "アドレス" ]
                        , Html.input
                            [ Attr.id "server-address"
                            , Attr.type_ "text"
                            , Attr.value dialog.address
                            , Attr.disabled (dialog.source /= Server)
                            , Attr.attribute "aria-describedby"
                                (if dialog.error /= Nothing then
                                    "connect-error"

                                 else
                                    ""
                                )
                            , Events.onInput ConnectAddressChanged
                            ]
                            []
                        ]
                     ]
                        ++ dialogError
                        ++ [ Html.div [ Attr.class "connect-actions" ]
                            [ Html.button
                                [ Attr.id "connect-cancel"
                                , Attr.type_ "button"
                                , Attr.class "plain"
                                , Events.onClick ConnectDialogCancelled
                                ]
                                [ Html.text "キャンセル" ]
                            , Html.button
                                [ Attr.id "connect-confirm"
                                , Attr.type_ "button"
                                , Attr.class "go"
                                , Events.onClick ConnectDialogConfirmed
                                ]
                                [ Html.text confirmLabel ]
                            ]
                           ]
                    )
                ]


connectOption : String -> String -> String -> Bool -> Bool -> String -> ConnectionSource -> Html.Html Msg
connectOption value label description checked usable reason source =
    Html.label [ Attr.class "connect-option" ]
        [ Html.input
            [ Attr.type_ "radio"
            , Attr.name "connect-source"
            , Attr.value value
            , Attr.checked checked
            , Attr.disabled (not usable)
            , Attr.attribute "aria-label" label
            , Events.onCheck (\_ -> ConnectSourceSelected source)
            ]
            []
        , Html.span [ Attr.class "connect-option-text" ]
            [ Html.span [ Attr.class "connect-option-name" ] [ Html.text label ]
            , Html.span [ Attr.class "connect-option-desc" ] [ Html.text description ]
            , if usable then
                Html.text ""

              else
                Html.span [ Attr.class "connect-reason" ] [ Html.text reason ]
            ]
        ]


connectionKey : Connection -> Bool -> String
connectionKey connection lost =
    case connection of
        Unsupported ->
            "none"

        Disconnected ->
            if lost then
                "lost"

            else
                "off"

        Connecting ->
            "busy"

        Connected ->
            "on"

        Disconnecting ->
            "busy"

        Reconnecting ->
            "busy"


connectionLabel : Connection -> Bool -> String
connectionLabel connection lost =
    case connection of
        Unsupported ->
            "このブラウザは非対応"

        Disconnected ->
            if lost then
                "接続が切れました"

            else
                "未接続"

        Connecting ->
            "接続しています…"

        Connected ->
            "接続済み"

        Disconnecting ->
            "切断しています…"

        Reconnecting ->
            "再接続しています…"


connectionIcon : String -> Html.Html Msg
connectionIcon key =
    let
        svg attrs children =
            Svg.svg
                ([ A.viewBox "0 0 18 18"
                 , Attr.attribute "aria-hidden" "true"
                 ]
                    ++ attrs
                )
                children
    in
    case key of
        "busy" ->
            svg []
                [ Svg.circle
                    [ A.cx "9"
                    , A.cy "9"
                    , A.r "6.5"
                    , A.fill "none"
                    , A.stroke "currentColor"
                    , A.strokeWidth "3"
                    , A.strokeDasharray "26 15"
                    ]
                    []
                ]

        "on" ->
            svg []
                [ Svg.circle [ A.cx "9", A.cy "9", A.r "8", A.fill "#ffffff" ] []
                , Svg.path
                    [ A.d "M5 9.3l2.8 2.8L13 6.6"
                    , A.fill "none"
                    , A.stroke "#0a7450"
                    , A.strokeWidth "2.4"
                    ]
                    []
                ]

        "lost" ->
            svg []
                [ Svg.circle [ A.cx "9", A.cy "9", A.r "8", A.fill "#ffffff" ] []
                , Svg.path
                    [ A.d "M6 6l6 6M12 6l-6 6"
                    , A.fill "none"
                    , A.stroke "#b0143a"
                    , A.strokeWidth "2.4"
                    ]
                    []
                ]

        "none" ->
            svg []
                [ Svg.circle
                    [ A.cx "9"
                    , A.cy "9"
                    , A.r "6.5"
                    , A.fill "none"
                    , A.stroke "currentColor"
                    , A.strokeWidth "2.2"
                    ]
                    []
                , Svg.line
                    [ A.x1 "4.5"
                    , A.y1 "13.5"
                    , A.x2 "13.5"
                    , A.y2 "4.5"
                    , A.stroke "currentColor"
                    , A.strokeWidth "2.2"
                    ]
                    []
                ]

        _ ->
            svg []
                [ Svg.circle
                    [ A.cx "9"
                    , A.cy "9"
                    , A.r "6.5"
                    , A.fill "none"
                    , A.stroke "currentColor"
                    , A.strokeWidth "2.5"
                    ]
                    []
                ]


runBandView : ViewModel -> Html.Html Msg
runBandView model =
    let
        rows =
            Array.length model.measurement.rows

        ( tone, heading, mainLabel ) =
            runBandContent model

        mainDisabled =
            model.playing
                || model.connection == Unsupported
                || model.connection == Connecting
                || model.connection == Disconnecting
    in
    Html.section
        [ Attr.id "run"
        , Attr.class "run"
        , Attr.attribute "data-tone" tone
        ]
        [ Html.div [ Attr.class "run-main" ]
            [ Html.h2
                [ Attr.id "phase-status"
                , Attr.attribute "aria-live" "polite"
                , Attr.attribute "aria-atomic" "true"
                ]
                heading
            , Html.p [ Attr.id "phase-detail", Attr.class "run-detail" ]
                [ Html.text (runDetail model) ]
            ]
        , Html.div [ Attr.class "counts", Attr.attribute "aria-hidden" "true" ]
            (elapsedView model.elapsedSeconds ++ pointCountView rows)
        , Html.div [ Attr.class "btns" ]
            [ Html.button
                [ Attr.id "primary-action"
                , Attr.type_ "button"
                , Attr.class "main"
                , Attr.disabled mainDisabled
                , Events.onClick WaitPressed
                ]
                [ Html.text mainLabel ]
            , Html.button
                [ Attr.type_ "button"
                , Attr.class "sub"
                , Events.onClick ResetPressed
                ]
                [ Html.text "リセット" ]
            ]
        ]


runBandContent : ViewModel -> ( String, List (Html.Html Msg), String )
runBandContent model =
    let
        ( tone, heading, mainLabel ) =
            case model.measurement.phase of
                Idle ->
                    ( "plate", [ Html.text "測定を始めましょう" ], "測定待機" )

                Armed ->
                    ( "wait"
                    , [ Html.text "WT-2000の"
                      , Html.span [ Attr.class "knob", Attr.attribute "aria-hidden" "true" ] []
                      , Html.text "赤ボタンを押してください"
                      ]
                    , "待機を解除"
                    )

                Measuring ->
                    ( "live", [ Html.text "測定しています" ], "測定を終了" )

                Ended Completed ->
                    ( "plate", [ Html.text "測定が終わりました" ], "次の測定を待機" )

                Ended StoppedEarly ->
                    ( "plate", [ Html.text "途中で終了しました" ], "次の測定を待機" )

                Ended StoppedInApp ->
                    ( "plate", [ Html.text "アプリで終了しました" ], "次の測定を待機" )

                Ended TimedOut ->
                    ( "plate", [ Html.text "時間切れで終了しました" ], "次の測定を待機" )

                Ended ConnectionLost ->
                    ( "plate", [ Html.text "切断により中断しました" ], "測定待機" )

                Ended ReplayEnded ->
                    ( "plate", [ Html.text "再生が終わりました" ], "次の測定を待機" )
    in
    if model.playing then
        ( tone, [ Html.text "生データを再生しています" ], mainLabel )

    else
        ( tone, heading, mainLabel )


runDetail : ViewModel -> String
runDetail model =
    let
        rows =
            Array.length model.measurement.rows
    in
    if model.measurement.phase == Armed && rows > 0 then
        "測定が始まると、表示中のグラフは消えます"

    else
        case model.measurement.phase of
            Idle ->
                if model.connection == Unsupported then
                    "下の「生データ」から、ファイルを選んでください。"

                else
                    "［測定待機］を押すと、接続してから待機します。"

            Armed ->
                "データが届くと、測定が始まります。"

            Measuring ->
                "3,000打点で自動的に終わります。"

            Ended _ ->
                if String.isEmpty model.graphMeasurement.condition then
                    "グラフをなぞると、日差を読み取れます。"

                else
                    model.graphMeasurement.condition


elapsedView : Maybe Int -> List (Html.Html Msg)
elapsedView maybeSeconds =
    case maybeSeconds of
        Just seconds ->
            [ Html.div [ Attr.id "elapsed-status", Attr.class "count" ]
                [ Html.span [] [ Html.text (formatElapsed seconds) ]
                , Html.small [] [ Html.text "経過" ]
                ]
            ]

        Nothing ->
            []


pointCountView : Int -> List (Html.Html Msg)
pointCountView rows =
    if rows > 0 then
        [ Html.div [ Attr.id "point-count", Attr.class "count" ]
            [ Html.span [] [ Html.text (formatWithCommas (rows * 8)) ]
            , Html.small [] [ Html.text " / 3,000 打点" ]
            ]
        ]

    else
        []


progressView : ViewModel -> Html.Html Msg
progressView model =
    let
        rows =
            Array.length model.measurement.rows

        beats =
            rows * 8

        width =
            clamp 0 100 (toFloat beats * 100 / 3000)

        phase =
            model.measurement.phase

        cut =
            phase == Ended ConnectionLost || phase == Ended TimedOut

        jade =
            phase == Measuring || (case phase of
                                    Ended _ ->
                                        True

                                    _ ->
                                        False
                                  )

        class =
            "prog"
                ++ (if cut then
                        " cut"

                    else if jade then
                        " jade"

                    else
                        " idle"
                   )
    in
    Html.div
        [ Attr.id "progress"
        , Attr.class class
        , Attr.attribute "role" "progressbar"
        , Attr.attribute "aria-label" "測定の進み具合"
        , Attr.attribute "aria-valuemin" "0"
        , Attr.attribute "aria-valuemax" "3000"
        , Attr.attribute "aria-valuenow" (String.fromInt beats)
        ]
        [ Html.i [ Attr.style "width" (String.fromFloat width ++ "%") ] [] ]


noticesView : ViewModel -> Html.Html Msg
noticesView model =
    Html.div [ Attr.class "notices" ]
        (saveDialogView model.saveDialog
            ++ unsupportedNoteView model.connection
            ++ copyNoteView model.copySupported (Array.isEmpty model.measurement.rows)
            ++ errorView model
            ++ warningView model.warnings
            ++ staleView model.stale
            ++ timeoutView model.measurement.phase
            ++ noBeatsView model.noBeats
            ++ noticeView model.notice
            ++ finishNoticeView model.finishNotice
        )


unsupportedNoteView : Connection -> List (Html.Html Msg)
unsupportedNoteView connection =
    if connection == Unsupported then
        [ Html.div [ Attr.id "unsupported-note", Attr.class "note err", Attr.attribute "role" "note" ]
            [ Html.p [ Attr.id "unsupported-message" ]
                [ Html.text "このブラウザは機器との接続に対応していません。PC版のChromeまたはEdgeで開いてください。" ]
            , Html.p [] [ Html.text "生データの再生、表示、保存は使えます。" ]
            ]
        ]

    else
        []


copyNoteView : Bool -> Bool -> List (Html.Html Msg)
copyNoteView copySupported noRows =
    if copySupported || noRows then
        []

    else
        [ Html.p [ Attr.id "copy-note", Attr.class "note info" ]
            [ Html.text "HTTP接続ではコピーを使えません。［保存］をお使いください。" ]
        ]


staleView : Bool -> List (Html.Html Msg)
staleView stale =
    if stale then
        [ Html.p [ Attr.id "stale-warning", Attr.class "note warn", Attr.attribute "role" "status" ]
            [ Html.text "データが届いていません。時計が外れていないか確認してください" ]
        ]

    else
        []


timeoutView : Phase -> List (Html.Html Msg)
timeoutView phase =
    case phase of
        Ended TimedOut ->
            [ Html.p
                [ Attr.id "timeout-message"
                , Attr.class "note warn"
                , Attr.attribute "role" "status"
                , Attr.attribute "aria-live" "polite"
                ]
                [ Html.text "最大測定時間を超えたため、測定を終了しました。WT-2000が測定中の場合は、緑ボタンと青ボタンを同時に押して停止してください。" ]
            ]

        _ ->
            []


noBeatsView : Bool -> List (Html.Html Msg)
noBeatsView noBeats =
    if noBeats then
        [ Html.p
            [ Attr.id "no-beats-message"
            , Attr.class "note err"
            , Attr.attribute "role" "status"
            , Attr.attribute "aria-live" "polite"
            ]
            [ Html.text "時計の音を検出できませんでした。時計の位置と感度つまみを確認してください" ]
        ]

    else
        []


noticeView : Maybe String -> List (Html.Html Msg)
noticeView maybeNotice =
    case maybeNotice of
        Just notice ->
            [ Html.div [ Attr.id "notice", Attr.class "note info", Attr.attribute "role" "status" ]
                [ Html.span [] [ Html.text notice ]
                , Html.button
                    [ Attr.type_ "button"
                    , Attr.class "link"
                    , Events.onClick DismissNotice
                    ]
                    [ Html.text "閉じる" ]
                ]
            ]

        Nothing ->
            []


finishNoticeView : Maybe String -> List (Html.Html Msg)
finishNoticeView maybeNotice =
    case maybeNotice of
        Just notice ->
            [ Html.div [ Attr.id "finish-notice", Attr.class "note ok", Attr.attribute "role" "status" ]
                [ Html.text notice ]
            ]

        Nothing ->
            []


warningView : List Warning -> List (Html.Html Msg)
warningView warnings =
    if List.isEmpty warnings then
        []

    else
        let
            total =
                List.sum (List.map .count warnings)
        in
        [ Html.details [ Attr.id "warnings", Attr.class "note warn" ]
            [ Html.summary [] [ Html.text ("警告 (" ++ String.fromInt total ++ "件)") ]
            , Html.ul []
                (List.map
                    (\w ->
                        Html.li []
                            [ Html.text (Graph.errorText w.code ++ " ×" ++ String.fromInt w.count) ]
                    )
                    warnings
                )
            ]
        ]


errorView : ViewModel -> List (Html.Html Msg)
errorView model =
    if List.isEmpty model.errors then
        []

    else
        [ Html.div [ Attr.id "errors", Attr.class "note err", Attr.attribute "role" "alert" ]
            (List.map
                (\code ->
                    Html.div [ Attr.class "error-row" ]
                        [ Html.span [] [ Html.text (Graph.errorText code) ]
                        , if (code == "port-lost" || code == "pi-gap") && model.connection == Disconnected then
                            Html.button
                                [ Attr.id "reconnect"
                                , Attr.type_ "button"
                                , Attr.class "plain"
                                , Attr.disabled model.playing
                                , Events.onClick ConnectPressed
                                ]
                                [ Html.text "再接続" ]

                          else if code == "pi-unreachable" || String.startsWith "pi-device-" code then
                            Html.button
                                [ Attr.id "change-source-error"
                                , Attr.type_ "button"
                                , Attr.class "plain"
                                , Attr.disabled model.playing
                                , Events.onClick ChangeSourcePressed
                                ]
                                [ Html.text "接続先を変更" ]

                          else
                            Html.text ""
                        ]
                )
                model.errors
            )
        ]


saveDialogView : Maybe SaveDialog -> List (Html.Html Msg)
saveDialogView dialog =
    case dialog of
        Just d ->
            [ Html.div [ Attr.class "save" ]
                [ Html.label [ Attr.for "save-filename" ] [ Html.text "ファイル名" ]
                , Html.input
                    [ Attr.id "save-filename"
                    , Attr.type_ "text"
                    , Attr.value d.filename
                    , Attr.autofocus True
                    , Events.onInput SaveFilenameChanged
                    , Events.on "keydown" saveKeyDecoder
                    ]
                    []
                , Html.span [] [ Html.text ".png" ]
                , Html.button
                    [ Attr.type_ "button"
                    , Attr.class "go"
                    , Events.onClick SaveDialogConfirmed
                    ]
                    [ Html.text "ダウンロード" ]
                , Html.button
                    [ Attr.id "save-cancel"
                    , Attr.type_ "button"
                    , Attr.class "link"
                    , Events.onClick SaveDialogCancelled
                    ]
                    [ Html.text "キャンセル" ]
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


toolsView : ViewModel -> Html.Html Msg
toolsView model =
    Html.div [ Attr.class "tools" ]
        ([ Html.input
            [ Attr.id "title-input"
            , Attr.type_ "text"
            , Attr.class "title"
            , Attr.attribute "aria-label" "タイトル"
            , Attr.placeholder "タイトルを入力（時計の名前など）"
            , Attr.value model.title
            , Events.onInput TitleChanged
            ]
            []
        , Html.span [ Attr.class "seg" ]
            [ Html.span [ Attr.class "seg-label" ] [ Html.text "向き" ]
            , Html.div
                [ Attr.class "seg-group"
                , Attr.attribute "role" "radiogroup"
                , Attr.attribute "aria-label" "向き"
                ]
                [ radioOption "orientation" "横" (model.settings.orientation == Horizontal) (SetOrientation Horizontal)
                , radioOption "orientation" "縦" (model.settings.orientation == Vertical) (SetOrientation Vertical)
                ]
            ]
        , Html.span [ Attr.class "seg" ]
            [ Html.span [ Attr.class "seg-label" ] [ Html.text "倍率" ]
            , Html.div
                [ Attr.class "seg-group"
                , Attr.attribute "role" "radiogroup"
                , Attr.attribute "aria-label" "倍率"
                ]
                [ radioOption "scale" "50" (model.settings.scale == 0.5) (SetScale 0.5)
                , radioOption "scale" "70" (model.settings.scale == 0.7) (SetScale 0.7)
                , radioOption "scale" "100" (model.settings.scale == 1.0) (SetScale 1.0)
                ]
            ]
        , checkLabel "目盛り" model.settings.showTicks True ToggleShowTicks
        , checkLabel "測定線" model.settings.showRateLines True ToggleShowRateLines
        , checkLabel "自動スクロール" model.settings.autoScroll True ToggleAutoScroll
        , checkLabel "7振動で表示" model.sevenBeat.checked model.sevenBeat.enabled ToggleSevenBeat
        , replayNavView model.replay
        ]
        )


replayNavView : Maybe { index : Int, count : Int, enabled : Bool } -> Html.Html Msg
replayNavView maybeReplay =
    case maybeReplay of
        Nothing ->
            Html.text ""

        Just replay ->
            Html.span [ Attr.class "replay-nav" ]
                [ Html.button
                    [ Attr.type_ "button"
                    , Attr.class "plain"
                    , Attr.disabled (not replay.enabled || replay.index <= 0)
                    , Events.onClick (ReplayMeasurement (replay.index - 1))
                    ]
                    [ Html.text "前の測定" ]
                , Html.span
                    [ Attr.id "replay-position"
                    , Attr.class "replay-position"
                    ]
                    [ Html.text
                        (String.fromInt replay.count
                            ++ "回中"
                            ++ String.fromInt (replay.index + 1)
                            ++ "回目"
                        )
                    ]
                , Html.button
                    [ Attr.type_ "button"
                    , Attr.class "plain"
                    , Attr.disabled (not replay.enabled || replay.index >= replay.count - 1)
                    , Events.onClick (ReplayMeasurement (replay.index + 1))
                    ]
                    [ Html.text "次の測定" ]
                ]


radioOption : String -> String -> Bool -> Msg -> Html.Html Msg
radioOption name label checked msg =
    Html.label [ Attr.class "seg-option" ]
        [ Html.input
            [ Attr.type_ "radio"
            , Attr.name name
            , Attr.class "seg-input"
            , Attr.checked checked
            , Events.onCheck (\_ -> msg)
            ]
            []
        , Html.span [] [ Html.text label ]
        ]


checkLabel : String -> Bool -> Bool -> Msg -> Html.Html Msg
checkLabel label value enabled msg =
    Html.label [ Attr.class "chk" ]
        [ Html.input
            [ Attr.type_ "checkbox"
            , Attr.checked value
            , Attr.disabled (not enabled)
            , Events.onCheck (\_ -> msg)
            ]
            []
        , Html.span [] [ Html.text label ]
        ]


stageView : ViewModel -> Html.Html Msg
stageView model =
    let
        rows =
            Array.length model.measurement.rows

        verticalLayout =
            model.settings.orientation == Vertical
                && (rows > 0 || model.measurement.phase == Armed)

        class =
            "stage" ++ (if verticalLayout then " v" else "")
    in
    Html.main_ [ Attr.id "stage", Attr.class class ]
        [ paperView model rows
        , underView model
        ]


paperView : ViewModel -> Int -> Html.Html Msg
paperView model rows =
    if rows > 0 then
        Html.div
            [ Attr.id "graph-scroll"
            , Attr.class "paper"
            , Attr.attribute "tabindex" "0"
            , Attr.attribute "aria-label" "グラフ"
            ]
            [ Html.div [ Attr.class "relative inline-block" ]
                [ Graph.view
                    model.title
                    model.settings
                    model.graphMeasurement
                    model.rateLines
                    model.selectedRateLineId
                    model.previewLine
                    model.sevenBeat.checked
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

    else if model.measurement.phase == Armed then
        Html.div
            [ Attr.id "paper"
            , Attr.class "paper waiting-paper"
            , Attr.attribute "tabindex" "0"
            , Attr.attribute "aria-label" "グラフ"
            ]
            [ Html.div [ Attr.class "relative inline-block" ]
                [ Graph.view
                    model.title
                    model.settings
                    model.graphMeasurement
                    model.rateLines
                    model.selectedRateLineId
                    Nothing
                    model.sevenBeat.checked
                ]
            ]

    else
        Html.div [ Attr.id "instructions", Attr.class "paper" ]
            [ Html.div [ Attr.class "steps" ]
                ([ Html.h3 [] [ Html.text "測定の手順" ]
                 , Html.ol []
                    [ Html.li [] [ Html.span [] [ Html.text "時計をWT-2000にセットします。" ] ]
                    , Html.li [] [ Html.span [] [ Html.text "［測定待機］を押します。初めてのときは、接続先を選びます。" ] ]
                    , Html.li []
                        [ Html.span []
                            [ Html.text "WT-2000で『タイムグラフ』を選び、"
                            , Html.span [ Attr.class "knob", Attr.attribute "aria-hidden" "true" ] []
                            , Html.text "赤ボタンを押します。"
                            ]
                        ]
                    ]
                 ]
                    ++ (if model.canRecover then
                            [ Html.div [ Attr.class "recover" ]
                                [ Html.p [] [ Html.text "Piに直前の測定が残っています。" ]
                                , Html.button
                                    [ Attr.id "recover-measurement"
                                    , Attr.type_ "button"
                                    , Attr.class "plain"
                                    , Events.onClick RecoverPressed
                                    ]
                                    [ Html.text "直前の測定を取り戻す" ]
                                ]
                            ]

                        else
                            []
                       )
                )
            ]


pointerDecoder : (Float -> Float -> Msg) -> Json.Decode.Decoder Msg
pointerDecoder construct =
    Json.Decode.map2 construct
        (Json.Decode.field "offsetX" Json.Decode.float)
        (Json.Decode.field "offsetY" Json.Decode.float)


underView : ViewModel -> Html.Html Msg
underView model =
    Html.div [ Attr.class "under" ]
        [ instrumentView model
        , rateLineView model.rateLines model.selectedRateLineId
        , optionsView model
        ]


selectedRateLine : ViewModel -> Maybe RateLine
selectedRateLine model =
    case model.selectedRateLineId of
        Nothing ->
            Nothing

        Just id ->
            List.head (List.filter (\l -> l.id == id) model.rateLines)


instrumentView : ViewModel -> Html.Html Msg
instrumentView model =
    let
        selected =
            selectedRateLine model

        angle =
            Instrument.needleAngle selected

        value =
            Instrument.valueText selected

        hasLine =
            selected /= Nothing

        unitVisible =
            hasLine && value /= "—"

        label =
            Instrument.screenReaderText selected
    in
    Html.div
        [ Attr.id "dial"
        , Attr.class "dialbox"
        , Attr.attribute "role" "img"
        , Attr.attribute "aria-label" label
        ]
        [ Svg.svg
            [ A.viewBox "0 0 210 200"
            , Attr.attribute "aria-hidden" "true"
            ]
            ([ Svg.circle
                [ A.cx "105"
                , A.cy "100"
                , A.r "98"
                , A.fill "#ffffff"
                ]
                []
             ]
                ++ dialTicks
                ++ needleNodes angle
                ++ [ Svg.circle
                        [ A.cx "105"
                        , A.cy "100"
                        , A.r "7"
                        , A.fill "#b0143a"
                        , A.stroke "#1c3767"
                        , A.strokeWidth "2.5"
                        ]
                        []
                   ]
                ++ valueNodes value hasLine unitVisible
            )
        ]


dialTicks : List (Svg.Svg Msg)
dialTicks =
    let
        values =
            List.map (\i -> i * 5) (List.range -12 12)

        tick v =
            let
                big =
                    modBy 20 (abs v) == 0

                ( x1, y1 ) =
                    dialPoint v 92

                ( x2, y2 ) =
                    dialPoint v
                        (if big then
                            78

                         else
                            85
                        )

                color =
                    if v > 0 then
                        "#b0143a"

                    else if v < 0 then
                        "#1c3767"

                    else
                        "#17212d"
            in
            Svg.line
                [ A.x1 (String.fromFloat x1)
                , A.y1 (String.fromFloat y1)
                , A.x2 (String.fromFloat x2)
                , A.y2 (String.fromFloat y2)
                , A.stroke color
                , A.strokeWidth
                    (if big then
                        "2.5"

                     else
                        "1.2"
                    )
                ]
                []
                :: (if big then
                        let
                            ( lx, ly ) =
                                dialPoint v 64
                        in
                        [ Svg.text_
                            [ A.x (String.fromFloat lx)
                            , A.y (String.fromFloat (ly + 5))
                            , A.textAnchor "middle"
                            , A.fontSize "14"
                            , A.fill "#17212d"
                            , A.fontFamily "DIN Alternate, Bahnschrift, sans-serif"
                            ]
                            [ Svg.text (dialLabel v) ]
                        ]

                    else
                        []
                   )
    in
    List.concatMap tick values


dialPoint : Int -> Float -> ( Float, Float )
dialPoint value radius =
    let
        angle =
            toFloat value * 2 * pi / 180
    in
    ( 105 + radius * sin angle, 100 - radius * cos angle )


dialLabel : Int -> String
dialLabel value =
    if value > 0 then
        "+" ++ String.fromInt value

    else if value < 0 then
        "−" ++ String.fromInt (abs value)

    else
        "0"


needleNodes : Maybe Float -> List (Svg.Svg Msg)
needleNodes maybeAngle =
    case maybeAngle of
        Nothing ->
            []

        Just angle ->
            [ Svg.g
                [ Attr.attribute "data-needle" "true"
                , A.transform ("rotate(" ++ String.fromFloat angle ++ " 105 100)")
                ]
                [ Svg.path
                    [ A.d "M105 18l4.5 70-4.5 34-4.5-34z"
                    , A.fill "#1c3767"
                    ]
                    []
                ]
            ]


valueNodes : String -> Bool -> Bool -> List (Svg.Svg Msg)
valueNodes value hasLine unitVisible =
    [ Svg.text_
        [ A.id "instrument-value"
        , A.x "105"
        , A.y
            (if hasLine then
                "158"

             else
                "154"
            )
        , A.textAnchor "middle"
        , A.fontSize
            (if hasLine then
                "29"

             else
                "12.5"
            )
        , A.fill "#17212d"
        , A.fontFamily "DIN Alternate, Bahnschrift, Avenir Next, sans-serif"
        ]
        [ Svg.text value ]
    ]
        ++ (if unitVisible then
                [ Svg.text_
                    [ A.x "105"
                    , A.y "177"
                    , A.textAnchor "middle"
                    , A.fontSize "13"
                    , A.fill "#465463"
                    ]
                    [ Svg.text "秒/日" ]
                ]

            else
                []
           )


rateLineView : List RateLine -> Maybe Int -> Html.Html Msg
rateLineView lines selectedId =
    Html.aside [ Attr.class "lines", Attr.attribute "aria-label" "測定線" ]
        [ Html.h3 [] [ Html.text "測定線" ]
        , if List.isEmpty lines then
            Html.p [ Attr.class "lines-empty" ]
                [ Html.text "グラフの上をドラッグすると線が引けて、日差を読み取れます。" ]

          else
            Html.ul [ Attr.id "rate-lines", Attr.class "lines-list" ]
                (List.indexedMap
                    (\i line ->
                        let
                            value =
                                Instrument.valueText (Just line)

                            selected =
                                Just line.id == selectedId
                        in
                        Html.li []
                            [ Html.button
                                [ Attr.type_ "button"
                                , Attr.class "pick"
                                , Attr.attribute "aria-pressed"
                                    (if selected then
                                        "true"

                                     else
                                        "false"
                                    )
                                , Events.onClick (SelectRateLine line.id)
                                ]
                                [ Html.span [ Attr.class "line-index" ] [ Html.text (String.fromInt (i + 1)) ]
                                , Html.b [] [ Html.text value ]
                                , if value /= "—" then
                                    Html.span [] [ Html.text "秒/日" ]

                                  else
                                    Html.text ""
                                ]
                            , Html.button
                                [ Attr.type_ "button"
                                , Attr.class "link"
                                , Attr.attribute "aria-label" ("測定線" ++ String.fromInt (i + 1) ++ "を削除")
                                , Events.onClick (DeleteRateLine line.id)
                                ]
                                [ Html.text "削除" ]
                            ]
                    )
                    lines
                )
        , Html.button
            [ Attr.type_ "button"
            , Attr.class "link"
            , Attr.disabled (List.isEmpty lines)
            , Events.onClick DeleteAllRateLines
            ]
            [ Html.text "すべて削除" ]
        ]


optionsView : ViewModel -> Html.Html Msg
optionsView model =
    Html.div [ Attr.class "opts" ]
        [ checkLabel "終了を通知" model.settings.notifyFinish True ToggleNotifyFinish
        , checkLabel "自動接続" model.settings.autoConnect True ToggleAutoConnect
        , Html.label [ Attr.class "print-pos" ]
            [ Html.span [] [ Html.text "印刷位置" ]
            , Html.select
                [ Events.onInput (\v -> SetPrintPosition (printPositionFromString v)) ]
                [ Html.option [ Attr.value "left", Attr.selected (model.settings.printPosition == LeftOrTop) ] [ Html.text "左または上" ]
                , Html.option [ Attr.value "center", Attr.selected (model.settings.printPosition == Center) ] [ Html.text "中央" ]
                , Html.option [ Attr.value "right", Attr.selected (model.settings.printPosition == RightOrBottom) ] [ Html.text "右または下" ]
                ]
            ]
        , captureView model
        ]


captureView : ViewModel -> Html.Html Msg
captureView model =
    let
        replayAllowed =
            not model.playing
                && (model.connection == Disconnected || model.connection == Unsupported)

        percent =
            clamp 0 100 (toFloat model.captureBytes * 100 / 4194304)

        full =
            model.captureFull || model.captureBytes >= 4194304
    in
    Html.details [ Attr.id "raw-data", Attr.class "raw" ]
        [ Html.summary []
            [ Html.text "生データ（"
            , Html.span [ Attr.id "raw-size" ] [ Html.text (formatCaptureSize model.captureBytes) ]
            , Html.text "）"
            ]
        , Html.div [ Attr.class "raw-body" ]
            [ Html.div
                [ Attr.id "raw-meter"
                , Attr.class
                    ("meter"
                        ++ (if full then
                                " full"

                            else
                                ""
                           )
                    )
                , Attr.attribute "role" "progressbar"
                , Attr.attribute "aria-label" "生データの使用量"
                , Attr.attribute "aria-valuemin" "0"
                , Attr.attribute "aria-valuemax" "4194304"
                , Attr.attribute "aria-valuenow" (String.fromInt model.captureBytes)
                ]
                [ Html.i [ Attr.style "width" (String.fromFloat percent ++ "%") ] [] ]
            , Html.p [ Attr.class "raw-limit" ] [ Html.text "上限 4 MB" ]
            , Html.div [ Attr.class "btns" ]
                [ Html.button
                    [ Attr.type_ "button"
                    , Attr.class "plain"
                    , Events.onClick SaveCapturePressed
                    ]
                    [ Html.text "保存" ]
                , Html.button
                    [ Attr.type_ "button"
                    , Attr.class "plain"
                    , Events.onClick ClearCapturePressed
                    ]
                    [ Html.text "消去" ]
                ]
            , Html.label [ Attr.class "replay-label" ]
                [ Html.span [] [ Html.text "ファイルを再生" ]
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
                Html.p [ Attr.class "raw-playing" ] [ Html.text "再生中…" ]

              else
                Html.text ""
            , Html.p [ Attr.class "raw-hint" ] [ Html.text "再生は切断中のみ。" ]
            ]
        ]


formatCaptureSize : Int -> String
formatCaptureSize bytes =
    if bytes < 1024 then
        String.fromInt bytes ++ " バイト"

    else
        String.fromInt (round (toFloat bytes / 1024)) ++ " KB"


noRowsButton : String -> Bool -> Msg -> Html.Html Msg
noRowsButton label disabled msg =
    Html.button
        [ Attr.type_ "button"
        , Attr.class "out-btn"
        , Attr.disabled disabled
        , Events.onClick msg
        ]
        [ Html.text label ]


printArea : ViewModel -> Html.Html Msg
printArea model =
    Html.div
        [ Attr.id "print-area"
        , Attr.class ("print-only " ++ printClass model.settings)
        ]
        [ Graph.exportView model.title model.settings model.graphMeasurement model.rateLines model.sevenBeat.checked
        , PrintGraph.view model.title model.settings model.graphMeasurement model.rateLines model.sevenBeat.checked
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


formatElapsed : Int -> String
formatElapsed seconds =
    String.fromInt (seconds // 60) ++ ":" ++ String.padLeft 2 '0' (String.fromInt (modBy 60 seconds))


formatWithCommas : Int -> String
formatWithCommas n =
    if n < 1000 then
        String.fromInt n

    else
        formatWithCommas (n // 1000) ++ "," ++ String.padLeft 3 '0' (String.fromInt (modBy 1000 n))
