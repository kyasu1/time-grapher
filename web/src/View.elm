module View exposing (view, printStyle, ViewModel)

import Array
import File
import Json.Decode
import Graph
import Html
import Html.Attributes as Attr
import Html.Events as Events
import Msg exposing (Msg(..), SaveDialog)
import Types exposing (Connection(..), Measurement, Orientation(..), Phase(..), PrintPosition(..), RateLine, Settings)


type alias ViewModel =
    { title : String
    , connection : Connection
    , measurement : Measurement
    , settings : Settings
    , rateLines : List RateLine
    , saveDialog : Maybe SaveDialog
    , captureBytes : Int
    , captureFull : Bool
    , notice : Maybe String
    , stale : Bool
    , playing : Bool
    , serialSupported : Bool
    , errors : List String
    }


view :
    ViewModel
    -> Html.Html Msg
view model =
    Html.div [ Attr.class "min-h-screen bg-gray-100 text-gray-900" ]
        [ Html.header
            [ Attr.class "screen-only flex flex-wrap items-center gap-3 bg-white px-4 py-3 shadow" ]
            [ Html.h1 [ Attr.class "text-xl font-bold" ] [ Html.text "Time Grapher" ]
            , Html.span [ Attr.class statusClass, Attr.attribute "aria-live" "polite" ] [ Html.text (statusText model.connection) ]
            , Html.div [ Attr.class "flex gap-2" ]
                [ if model.connection == Connected then
                    Html.button [ Attr.class btnClass, Events.onClick DisconnectPressed ] [ Html.text "切断" ]

                  else
                    Html.button [ Attr.class btnClass, Events.onClick ConnectPressed ] [ Html.text "接続" ]
                , Html.button [ Attr.class btnClass, Events.onClick ResetPressed ] [ Html.text "リセット" ]
                ]
            , Html.div [ Attr.class "ml-auto flex gap-2" ]
                [ Html.button [ Attr.class btnClass, Attr.disabled (Array.isEmpty model.measurement.rows), Events.onClick SavePressed ] [ Html.text "保存" ]
                , Html.button [ Attr.class btnClass, Attr.disabled (Array.isEmpty model.measurement.rows), Events.onClick CopyPressed ] [ Html.text "コピー" ]
                , Html.button [ Attr.class btnClass, Attr.disabled (Array.isEmpty model.measurement.rows), Events.onClick PrintPressed ] [ Html.text "印刷" ]
                ]
            ]
        , Html.main_
            [ Attr.class "screen-only flex flex-col gap-4 p-4 md:flex-row" ]
            [ Html.div [ Attr.class "min-w-0 flex-1" ]
                [ Html.div [ Attr.class "mb-2 flex items-center gap-3" ]
                    [ Html.span [] [ Html.text (phaseText model.measurement.phase) ]
                    , Html.span [] [ Html.text (String.fromInt (Array.length model.measurement.rows * 8) ++ " / 3,000 打点") ]
                    , if model.stale then
                        Html.span [ Attr.class "text-amber-600" ] [ Html.text "受信が止まっています" ]

                      else
                        Html.text ""
                    ]
                , if Array.isEmpty model.measurement.rows then
                    Html.div [ Attr.class "rounded border bg-white p-6" ]
                        (if model.serialSupported then
                            [ Html.p [] [ Html.text "1. 変換ケーブルをつなぐ" ]
                            , Html.p [] [ Html.text "2.［接続］でポートを選ぶ" ]
                            , Html.p [] [ Html.text "3. WT-2000で『タイムグラフ』を選び、測定を始める" ]
                            ]

                        else
                            [ Html.p [] [ Html.text "このブラウザは機器との接続に対応していません。PC版のChromeまたはEdgeで開いてください。" ]
                            ]
                        )

                  else
                    Html.text ""
                , if Array.isEmpty model.measurement.rows then
                    Html.text ""

                  else
                    Html.div
                        [ Attr.id "graph-scroll"
                        , Attr.class "overflow-auto rounded border bg-white"
                        , Attr.style "max-height" "80vh"
                        ]
                        [ graphWithOverlay model ]
                , warningView model.measurement
                , if Array.isEmpty model.measurement.rows then
                    Html.text ""

                  else
                    Html.p [ Attr.class "mt-2 text-sm text-gray-600" ] [ Html.text "次の測定を始めると、表示中のグラフは消えます" ]
                , Html.div []
                    (case model.notice of
                        Just n ->
                            [ Html.div [ Attr.class "mt-2 rounded bg-blue-50 px-3 py-2" ]
                                [ Html.span [] [ Html.text n ]
                                , Html.button [ Attr.class "ml-2", Events.onClick DismissNotice ] [ Html.text "閉じる" ]
                                ]
                            ]

                        Nothing ->
                            []
                    )
                , Html.ul [ Attr.class "mt-2 space-y-1 text-sm text-red-600" ]
                    (List.map (\e -> Html.li [] [ Html.text (Graph.errorText e) ]) model.errors)
                ]
            , sidebar model
            ]
        , printArea model
        ]


graphWithOverlay : ViewModel -> Html.Html Msg
graphWithOverlay model =
    Html.div [ Attr.class "relative" ]
        [ Graph.view model.title model.settings model.measurement model.rateLines
        , Html.div
            [ Attr.id "graph-overlay"
            , Attr.class "absolute inset-0"
            , Attr.style "cursor" "crosshair"
            , Events.on "pointerdown" (Json.Decode.map2 (\x y -> PointerDown x y) (Json.Decode.field "offsetX" Json.Decode.float) (Json.Decode.field "offsetY" Json.Decode.float))
            , Events.on "pointermove" (Json.Decode.map2 (\x y -> PointerMove x y) (Json.Decode.field "offsetX" Json.Decode.float) (Json.Decode.field "offsetY" Json.Decode.float))
            , Events.on "pointerup" (Json.Decode.succeed PointerUp)
            ]
            []
        ]


-- 簡易版: pointer イベントは main.ts の委譲で座標を送る代わりに、ここでは
-- Html.Events.mouse の offset を使う (pointerdown のみ)。移動・終了は
-- Main の subscriptions 経由で TS から shortcut 風に届く想定ではなく、
-- overlay は pointerdown のみを扱い、ドラッグ継続は TS の
-- pointermove/pointerup を window へ委譲して Elm へ送る。
-- (実装は main.ts の delegatePointerEvents 参照)


warningView : Measurement -> Html.Html Msg
warningView m =
    if List.isEmpty m.warnings then
        Html.text ""

    else
        Html.details [ Attr.class "mt-2 rounded border bg-white px-3 py-2" ]
            [ Html.summary [] [ Html.text ("警告 (" ++ String.fromInt (List.length m.warnings) ++ "件)") ]
            , Html.ul []
                (List.map
                    (\w ->
                        Html.li []
                            [ Html.text (Graph.errorText w.code ++ " ×" ++ String.fromInt w.count) ]
                    )
                    m.warnings
                )
            ]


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
            , Html.label [ Attr.class "mr-3" ] [ Html.input [ Attr.type_ "radio", Attr.checked (model.settings.orientation == Horizontal), Events.onCheck (\_ -> SetOrientation Horizontal) ] [], Html.text "横" ]
            , Html.label [] [ Html.input [ Attr.type_ "radio", Attr.checked (model.settings.orientation == Vertical), Events.onCheck (\_ -> SetOrientation Vertical) ] [], Html.text "縦" ]
            ]
        , Html.fieldset []
            [ Html.legend [ Attr.class "text-sm font-medium" ] [ Html.text "倍率" ]
            , Html.div [ Attr.class "flex gap-3" ]
                [ radioLabel (model.settings.scale == 0.5) (SetScale 0.5) "50"
                , radioLabel (model.settings.scale == 0.7) (SetScale 0.7) "70"
                , radioLabel (model.settings.scale == 1.0) (SetScale 1.0) "100"
                ]
            ]
        , checkLabel "目盛り" model.settings.showTicks ToggleShowTicks
        , checkLabel "自動スクロール" model.settings.autoScroll ToggleAutoScroll
        , checkLabel "測定線を表示" model.settings.showRateLines ToggleShowRateLines
        , checkLabel "終了を通知" model.settings.notifyFinish ToggleNotifyFinish
        , checkLabel "自動接続" model.settings.autoConnect ToggleAutoConnect
        , Html.label [ Attr.class "block" ]
            [ Html.span [ Attr.class "block text-sm font-medium" ] [ Html.text "印刷位置" ]
            , Html.select [ Attr.class "mt-1 w-full rounded border px-2 py-1", Events.onInput (\v -> SetPrintPosition (printPositionFromString v)) ]
                [ Html.option [ Attr.value "left", Attr.selected (model.settings.printPosition == LeftOrTop) ] [ Html.text "左または上" ]
                , Html.option [ Attr.value "center", Attr.selected (model.settings.printPosition == Center) ] [ Html.text "中央" ]
                , Html.option [ Attr.value "right", Attr.selected (model.settings.printPosition == RightOrBottom) ] [ Html.text "右または下" ]
                ]
            ]
        , rateLineView model.rateLines
        , captureView model
        , saveDialogView model.saveDialog
        ]


radioLabel : Bool -> Msg -> String -> Html.Html Msg
radioLabel checked msg label =
    Html.label [ Attr.class "mr-3" ]
        [ Html.input [ Attr.type_ "radio", Attr.checked checked, Events.onCheck (\_ -> msg) ] []
        , Html.text label
        ]


checkLabel : String -> Bool -> Msg -> Html.Html Msg
checkLabel label value msg =
    Html.label [ Attr.class "flex items-center gap-2" ]
        [ Html.input [ Attr.type_ "checkbox", Attr.checked value, Events.onCheck (\_ -> msg) ] []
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
                        [ Html.span [] [ Html.text (String.fromInt (i + 1) ++ "  " ++ rateLabel line) ]
                        , Html.button [ Attr.class "text-sm text-blue-600", Events.onClick (DeleteRateLine line.id) ] [ Html.text "削除" ]
                        ]
                )
                lines
            )
        , Html.button [ Attr.class "mt-1 text-sm text-blue-600", Events.onClick DeleteAllRateLines ] [ Html.text "すべて削除" ]
        ]


rateLabel : RateLine -> String
rateLabel line =
    -- Geometry.formatRate は Graph 経由でも使えるが循環を避けるためここで計算
    let
        dBeat =
            line.end.beat - line.start.beat
    in
    if abs dBeat < 8 then
        "—"

    else
        let
            r =
                -120 * (line.end.column - line.start.column) / dBeat

            rounded =
                toFloat (round (r * 10)) / 10
        in
        if rounded > 0 then
            "+" ++ String.fromFloat rounded ++ " 秒/日"

        else if rounded < 0 then
            String.fromFloat rounded ++ " 秒/日"

        else
            "0.0 秒/日"


captureView : ViewModel -> Html.Html Msg
captureView model =
    Html.details [ Attr.class "rounded border px-3 py-2" ]
        [ Html.summary [] [ Html.text "生データ" ]
        , Html.div [ Attr.class "mt-2 space-y-2 text-sm" ]
            [ Html.p [] [ Html.text (String.fromInt model.captureBytes ++ " バイト" ++ (if model.captureFull then "（上限）" else "")) ]
            , Html.div [ Attr.class "flex gap-2" ]
                [ Html.button [ Attr.class btnClass, Events.onClick SaveCapturePressed ] [ Html.text "保存" ]
                , Html.button [ Attr.class btnClass, Events.onClick ClearCapturePressed ] [ Html.text "消去" ]
                ]
            , Html.label []
                [ Html.span [] [ Html.text "再生: " ]
                , Html.input
                    [ Attr.type_ "file"
                    , Attr.accept ".bin"
                    , Attr.disabled (model.connection /= Disconnected || model.playing)
                    , Events.on "change" (Json.Decode.map (\f -> CaptureFileSelected (Array.fromList [ f ])) (Json.Decode.field "target" (Json.Decode.field "files" (Json.Decode.index 0 File.decoder))))
                    ]
                    []
                ]
            , Html.p [ Attr.class "text-xs text-gray-500" ] [ Html.text "再生は切断中のみ。" ]
            ]
        ]


saveDialogView : Maybe SaveDialog -> Html.Html Msg
saveDialogView dialog =
    case dialog of
        Just d ->
            Html.div [ Attr.class "rounded border bg-blue-50 p-3" ]
                [ Html.h3 [ Attr.class "text-sm font-medium" ] [ Html.text "保存" ]
                , Html.div [ Attr.class "mt-2 flex items-center gap-1" ]
                    [ Html.input
                        [ Attr.type_ "text"
                        , Attr.value d.filename
                        , Attr.class "w-full rounded border px-2 py-1"
                        , Attr.autofocus True
                        , Events.onInput SaveFilenameChanged
                        , Events.on "keydown"
                            (Json.Decode.map
                                (\code ->
                                    if code == 13 then
                                        SaveDialogConfirmed

                                    else if code == 27 then
                                        SaveDialogCancelled

                                    else
                                        NoOp
                                )
                                Events.keyCode
                            )
                        ]
                        []
                    , Html.span [] [ Html.text ".png" ]
                    ]
                , Html.div [ Attr.class "mt-2 flex gap-2" ]
                    [ Html.button [ Attr.class btnClass, Events.onClick SaveDialogConfirmed ] [ Html.text "ダウンロード" ]
                    , Html.button [ Attr.class btnClass, Events.onClick SaveDialogCancelled ] [ Html.text "キャンセル" ]
                    ]
                ]

        Nothing ->
            Html.text ""


printArea : ViewModel -> Html.Html Msg
printArea model =
    Html.div
        [ Attr.id "print-area"
        , Attr.class "print-only hidden print:block"
        , let
            ( prop, val ) = printStyle model.settings
          in
          Attr.style prop val
        ]
        [ Graph.exportView model.title model.settings model.measurement model.rateLines ]


printStyle : Settings -> ( String, String )
printStyle settings =
    case settings.orientation of
        Vertical ->
            case settings.printPosition of
                LeftOrTop ->
                    ( "height", "270mm" )

                Center ->
                    ( "height", "270mm" )

                RightOrBottom ->
                    ( "height", "270mm" )

        Horizontal ->
            case settings.printPosition of
                LeftOrTop ->
                    ( "width", "190mm" )

                Center ->
                    ( "width", "190mm" )

                RightOrBottom ->
                    ( "width", "190mm" )


printPositionFromString : String -> PrintPosition
printPositionFromString s =
    case s of
        "left" ->
            LeftOrTop

        "right" ->
            RightOrBottom

        _ ->
            Center


btnClass : String
btnClass =
    "rounded border bg-white px-3 py-1 hover:bg-gray-50 disabled:opacity-50"


statusClass : String
statusClass =
    "rounded px-2 py-1 text-sm font-medium"


statusText : Connection -> String
statusText c =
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
phaseText p =
    case p of
        Waiting ->
            "測定待ち"

        Measuring ->
            "測定中"

        Finished ->
            "測定終了"

        Interrupted ->
            "中断"
