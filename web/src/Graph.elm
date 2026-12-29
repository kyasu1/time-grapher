module Graph exposing (view, exportView, pointTransform, errorText)

import Array
import Geometry
import GridPreview
import Html
import Html.Attributes as HAttr
import Json.Decode
import Msg exposing (Msg(..))
import RateLine
import Svg
import Svg.Attributes as A
import Svg.Events
import Svg.Keyed as Keyed
import Svg.Lazy as Lazy
import TextFit
import Types exposing (Measurement, Orientation(..), Point, RateLine, Settings)


redColor : String
redColor =
    "#c00000"


blueColor : String
blueColor =
    "#0000b3"


blackColor : String
blackColor =
    "#000000"


lineRed : String
lineRed =
    "red"


errorText : String -> String
errorText code =
    case code of
        "port-open-failed" ->
            "ポートを開けませんでした。ほかのアプリやタブが使用していないか確認してください。"

        "port-lost" ->
            "機器との接続が切れました。ケーブルを確認してください。"

        "signals-failed" ->
            "制御信号を設定できませんでした。データが届かない場合は、別の変換ケーブルをお試しください。"

        "serial-error" ->
            "通信エラーがありました。グラフが乱れている可能性があります。"

        "capture-full" ->
            "生データの記録が上限に達しました。保存してから消去してください。"

        "export-failed" ->
            "画像を作成できませんでした。"

        "copy-failed" ->
            "コピーできませんでした。［保存］をお使いください。"

        "pi-unreachable" ->
            "サーバーに接続できません。アドレスと、Raspberry Piの電源、ネットワークを確認してください。"

        "pi-device-missing" ->
            "サーバーに変換ケーブルが見つかりません。Raspberry PiのUSB接続を確認してください。"

        "pi-device-ambiguous" ->
            "サーバーに変換ケーブルが複数つながっています。1本だけにするか、使うポートを設定してください。"

        "pi-device-error" ->
            "サーバーで変換ケーブルを開けませんでした。ケーブルを挿し直してください。"

        "pi-gap" ->
            "切断中のデータの一部を受け取れなかったため、続きから再開できませんでした。測定をやり直してください。"

        "pi-recover-gone" ->
            "直前の測定は、サーバーに残っていませんでした。［接続］を押して、測定をやり直してください。"

        "file-invalid" ->
            "ファイルを読み込めませんでした。4 MB以下の生データ（.bin）を選んでください。"

        "too-many-rows" ->
            "375行を超えた行は描かれませんでした。"

        "row-header" ->
            "行ヘッダが 30 01 ではありません。"

        "row-header-damaged" ->
            "行の先頭が乱れていましたが、続けて読み取りました。"

        "row-trailer" ->
            "行の終わりが 1D 2F で始まりません。"

        "gs-unknown" ->
            "未知の GS 命令がありました。"

        "text-overflow" ->
            "終了テキストが256バイトを超えた部分は捨てられました。"

        _ ->
            code


pointTransform : Orientation -> Float -> String
pointTransform o s =
    case o of
        Vertical ->
            "matrix(" ++ String.fromFloat (-s) ++ " 0 0 1 " ++ String.fromFloat (Geometry.side + Geometry.maxColumn * s) ++ " " ++ String.fromFloat Geometry.head ++ ")"

        Horizontal ->
            "matrix(0 " ++ String.fromFloat s ++ " 1 0 56 " ++ String.fromFloat (Geometry.head + Geometry.side) ++ ")"


view : String -> Settings -> Measurement -> List RateLine -> Maybe Int -> Maybe RateLine -> Bool -> Html.Html Msg
view title settings m lines selectedId preview sevenBeat =
    let
        o =
            settings.orientation

        s =
            settings.scale

        w =
            Geometry.graphWidth o s m.beats

        h =
            Geometry.graphHeight o s m.beats

        content =
            commonContentWithPreview o s settings.showTicks w h title m sevenBeat (gridPreviewLayer o s m)
                ++ (if settings.showRateLines then
                        List.map (\line -> rateLineInteractive o s m.beats (Just line.id == selectedId) line) lines
                            ++ (case preview of
                                    Just line ->
                                        [ rateLineVisual o s line, rateLineLabel o s m.beats line ]

                                    Nothing ->
                                        []
                               )

                    else
                        []
                   )
    in
    Svg.svg
        [ A.id "graph"
        , A.width (String.fromFloat w)
        , A.height (String.fromFloat h)
        , A.viewBox ("0 0 " ++ String.fromFloat w ++ " " ++ String.fromFloat h)
        , A.style "display:block"
        ]
        content


exportView : String -> Settings -> Measurement -> List RateLine -> Bool -> Html.Html msg
exportView title settings m lines sevenBeat =
    let
        exportSettings =
            { settings | scale = 1.0 }

        o =
            exportSettings.orientation

        s =
            exportSettings.scale

        w =
            Geometry.graphWidth o s m.beats

        h =
            Geometry.graphHeight o s m.beats

        content =
            commonContent o s exportSettings.showTicks w h title m sevenBeat
                ++ (if exportSettings.showRateLines then
                        List.map (rateLineExport o s m.beats) lines

                    else
                        []
                   )
    in
    Svg.svg
        [ A.id "export-graph"
        , A.width (String.fromFloat w)
        , A.height (String.fromFloat h)
        , A.viewBox ("0 0 " ++ String.fromFloat w ++ " " ++ String.fromFloat h)
        , A.style "display:block;background:white"
        ]
        content


conditionMargin : Float
conditionMargin =
    12


conditionFont : Float
conditionFont =
    13


conditionFontSize : Float -> Measurement -> Bool -> Float
conditionFontSize w m sevenBeat =
    if sevenBeat then
        TextFit.fitFontSize conditionFont (w - 2 * conditionMargin) m.condition

    else
        conditionFont


commonContent : Orientation -> Float -> Bool -> Float -> Float -> String -> Measurement -> Bool -> List (Svg.Svg msg)
commonContent o s showLabels w h title m sevenBeat =
    commonContentWithPreview o s showLabels w h title m sevenBeat []


commonContentWithPreview : Orientation -> Float -> Bool -> Float -> Float -> String -> Measurement -> Bool -> List (Svg.Svg msg) -> List (Svg.Svg msg)
commonContentWithPreview o s showLabels w h title m sevenBeat preview =
    [ Svg.rect
        [ A.x "0"
        , A.y "0"
        , A.width (String.fromFloat w)
        , A.height (String.fromFloat h)
        , A.fill "#ffffff"
        ]
        []
    , Svg.text_
        [ A.x "12"
        , A.y "22"
        , A.fontSize "16"
        , A.fill blackColor
        , A.fontFamily "sans-serif"
        , A.xmlSpace "preserve"
        ]
        [ Svg.text title ]
    , Svg.text_
        [ A.x (String.fromFloat conditionMargin)
        , A.y "41"
        , A.fontSize (String.fromFloat (conditionFontSize w m sevenBeat))
        , A.fill blackColor
        , A.fontFamily "sans-serif"
        , A.xmlSpace "preserve"
        ]
        [ Svg.text m.condition ]
    ]
        ++ tickMarkers o s m.beats
        ++ (if showLabels then tickLabels o s m.beats else [])
        ++ preview
        ++ [ pointsLayer o s m ]


gridPreviewLayer : Orientation -> Float -> Measurement -> List (Svg.Svg Msg)
gridPreviewLayer o s m =
    case GridPreview.previewParts m of
        Nothing ->
            []

        Just parts ->
            let
                previewPath kind path =
                    if String.isEmpty path then
                        []

                    else
                        [ Svg.path
                            [ A.d (Geometry.widenRowPath (1 / s) 1.0 path)
                            , A.fill previewColor
                            , A.stroke "none"
                            , HAttr.attribute "data-grid-kind" kind
                            ]
                            []
                        ]

                paths =
                    previewPath "frame-left" parts.frameLeft
                        ++ previewPath "frame-right" parts.frameRight
                        ++ previewPath "center" parts.center
                        ++ previewPath "separator" parts.separators
            in
            if List.isEmpty paths then
                []

            else
                [ Svg.g
                    [ A.transform (pointTransform o s)
                    , A.shapeRendering "crispEdges"
                    , HAttr.attribute "data-grid-preview" "true"
                    , HAttr.attribute "aria-hidden" "true"
                    ]
                    paths
                ]


previewColor : String
previewColor =
    "#b4bfc9"


tickMarkers : Orientation -> Float -> Float -> List (Svg.Svg msg)
tickMarkers o s beats =
    sideTickMarkers o s beats ++ endTickMarkers o s beats


tickLabels : Orientation -> Float -> Float -> List (Svg.Svg msg)
tickLabels o s beats =
    axisLabels o s beats ++ sideTickLabels o s beats ++ endTickLabels o s beats ++ endSymbols o s beats


axisLabels : Orientation -> Float -> Float -> List (Svg.Svg msg)
axisLabels o s beats =
    case o of
        Horizontal ->
            [ Svg.text_
                [ A.x "4"
                , A.y (String.fromFloat (Geometry.head + Geometry.side - 16))
                , A.fontSize "11"
                , A.fill redColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "start"
                , A.dominantBaseline "middle"
                ]
                [ Svg.text "日差＋" ]
            , Svg.text_
                [ A.x "4"
                , A.y (String.fromFloat (Geometry.head + Geometry.side + 384 * s + 16))
                , A.fontSize "11"
                , A.fill blueColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "start"
                , A.dominantBaseline "middle"
                ]
                [ Svg.text "日差－" ]
            ]

        Vertical ->
            let
                w =
                    Geometry.graphWidth o s beats
            in
            [ Svg.text_
                [ A.x (String.fromFloat (w - Geometry.side / 2))
                , A.y "56"
                , A.fontSize "12"
                , A.fill redColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "middle"
                , A.dominantBaseline "middle"
                ]
                [ Svg.text "＋" ]
            , Svg.text_
                [ A.x (String.fromFloat (Geometry.side / 2))
                , A.y "56"
                , A.fontSize "12"
                , A.fill blueColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "middle"
                , A.dominantBaseline "middle"
                ]
                [ Svg.text "－" ]
            ]


triangle : List ( Float, Float ) -> String -> Svg.Svg msg
triangle points fill =
    Svg.polygon
        [ A.points
            (points
                |> List.map (\( x, y ) -> String.fromFloat x ++ "," ++ String.fromFloat y)
                |> String.join " "
            )
        , A.fill fill
        , A.stroke "none"
        ]
        []


sideTickMarkers : Orientation -> Float -> Float -> List (Svg.Svg msg)
sideTickMarkers o s beats =
    List.concatMap
        (\( _, beat ) ->
            case o of
                Vertical ->
                    let
                        y =
                            Geometry.head + beat

                        xLeft =
                            Geometry.side

                        xRight =
                            Geometry.side + 384 * s
                    in
                    [ triangle [ ( xRight, y ), ( xRight + 6, y - 4 ), ( xRight + 6, y + 4 ) ] redColor
                    , triangle [ ( xLeft, y ), ( xLeft - 6, y - 4 ), ( xLeft - 6, y + 4 ) ] blueColor
                    ]

                Horizontal ->
                    let
                        x =
                            56 + beat

                        yTop =
                            Geometry.head + Geometry.side

                        yBottom =
                            Geometry.head + Geometry.side + 384 * s
                    in
                    [ triangle [ ( x, yTop ), ( x - 4, yTop - 6 ), ( x + 4, yTop - 6 ) ] redColor
                    , triangle [ ( x, yBottom ), ( x - 4, yBottom + 6 ), ( x + 4, yBottom + 6 ) ] blueColor
                    ]
        )
        (Geometry.sideTicks beats)


sideTickLabels : Orientation -> Float -> Float -> List (Svg.Svg msg)
sideTickLabels o s beats =
    List.concatMap
        (\( value, beat ) ->
            case o of
                Vertical ->
                    let
                        y =
                            Geometry.head + beat

                        xLeft =
                            Geometry.side

                        xRight =
                            Geometry.side + 384 * s
                    in
                    [ Svg.text_
                        [ A.x (String.fromFloat (xRight + 8))
                        , A.y (String.fromFloat y)
                        , A.fontSize "11"
                        , A.fill redColor
                        , A.fontFamily "sans-serif"
                        , A.textAnchor "start"
                        , A.dominantBaseline "middle"
                        ]
                        [ Svg.text ("+" ++ String.fromInt value) ]
                    , Svg.text_
                        [ A.x (String.fromFloat (xLeft - 8))
                        , A.y (String.fromFloat y)
                        , A.fontSize "11"
                        , A.fill blueColor
                        , A.fontFamily "sans-serif"
                        , A.textAnchor "end"
                        , A.dominantBaseline "middle"
                        ]
                        [ Svg.text ("-" ++ String.fromInt value) ]
                    ]

                Horizontal ->
                    let
                        x =
                            56 + beat

                        yTop =
                            Geometry.head + Geometry.side

                        yBottom =
                            Geometry.head + Geometry.side + 384 * s
                    in
                    [ Svg.text_
                        [ A.x (String.fromFloat x)
                        , A.y (String.fromFloat (yTop - 16))
                        , A.fontSize "11"
                        , A.fill redColor
                        , A.fontFamily "sans-serif"
                        , A.textAnchor "middle"
                        , A.dominantBaseline "middle"
                        ]
                        [ Svg.text ("+" ++ String.fromInt value) ]
                    , Svg.text_
                        [ A.x (String.fromFloat x)
                        , A.y (String.fromFloat (yBottom + 16))
                        , A.fontSize "11"
                        , A.fill blueColor
                        , A.fontFamily "sans-serif"
                        , A.textAnchor "middle"
                        , A.dominantBaseline "middle"
                        ]
                        [ Svg.text ("-" ++ String.fromInt value) ]
                    ]
        )
        (Geometry.sideTicks beats)


endTickMarkers : Orientation -> Float -> Float -> List (Svg.Svg msg)
endTickMarkers o s beats =
    List.map
        (\( value, column ) ->
            let
                color =
                    if value > 0 then
                        redColor

                    else if value < 0 then
                        blueColor

                    else
                        blackColor
            in
            case o of
                Vertical ->
                    let
                        x =
                            Geometry.side + (Geometry.maxColumn - column) * s

                        y0 =
                            Geometry.head + beats
                    in
                    endTickLine x y0 x (y0 + 6) color

                Horizontal ->
                    let
                        x0 =
                            56 + beats

                        y =
                            Geometry.head + Geometry.side + column * s
                    in
                    endTickLine x0 y (x0 + 6) y color
        )
        (Geometry.endTicks beats)


endTickLine : Float -> Float -> Float -> Float -> String -> Svg.Svg msg
endTickLine x1 y1 x2 y2 color =
    Svg.line
        [ A.x1 (String.fromFloat x1)
        , A.y1 (String.fromFloat y1)
        , A.x2 (String.fromFloat x2)
        , A.y2 (String.fromFloat y2)
        , A.stroke color
        , A.strokeWidth "1.5"
        , A.strokeLinecap "butt"
        , HAttr.attribute "data-end-tick" "true"
        ]
        []


endTickLabels : Orientation -> Float -> Float -> List (Svg.Svg msg)
endTickLabels o s beats =
    List.map
        (\( value, column ) ->
            let
                fill =
                    if value > 0 then
                        redColor

                    else if value < 0 then
                        blueColor

                    else
                        blackColor

                label =
                    String.fromInt (abs value)
            in
            case o of
                Vertical ->
                    Svg.text_
                        [ A.x (String.fromFloat (Geometry.side + (Geometry.maxColumn - column) * s))
                        , A.y (String.fromFloat (Geometry.head + beats + 14))
                        , A.fontSize "10"
                        , A.fill fill
                        , A.fontFamily "sans-serif"
                        , A.textAnchor "middle"
                        , A.dominantBaseline "middle"
                        , HAttr.attribute "data-end-label" "true"
                        ]
                        [ Svg.text label ]

                Horizontal ->
                    Svg.text_
                        [ A.x (String.fromFloat (56 + beats + 14))
                        , A.y (String.fromFloat (Geometry.head + Geometry.side + column * s))
                        , A.fontSize "10"
                        , A.fill fill
                        , A.fontFamily "sans-serif"
                        , A.textAnchor "middle"
                        , A.dominantBaseline "middle"
                        , HAttr.attribute "data-end-label" "true"
                        ]
                        [ Svg.text label ]
        )
        (Geometry.endTicks beats)


endSymbols : Orientation -> Float -> Float -> List (Svg.Svg msg)
endSymbols o s beats =
    let
        symbolFont =
            "14"

        offset =
            9.0
    in
    case o of
        Horizontal ->
            let
                x =
                    56 + beats + 14
            in
            [ Svg.text_
                [ A.x (String.fromFloat x)
                , A.y (String.fromFloat (Geometry.head + Geometry.side - offset))
                , A.fontSize symbolFont
                , A.fill redColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "middle"
                , A.dominantBaseline "middle"
                , HAttr.attribute "data-end-symbol" "plus"
                ]
                [ Svg.text "＋" ]
            , Svg.text_
                [ A.x (String.fromFloat x)
                , A.y (String.fromFloat (Geometry.head + Geometry.side + 384 * s + offset))
                , A.fontSize symbolFont
                , A.fill blueColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "middle"
                , A.dominantBaseline "middle"
                , HAttr.attribute "data-end-symbol" "minus"
                ]
                [ Svg.text "－" ]
            ]

        Vertical ->
            let
                y =
                    Geometry.head + beats + 14
            in
            [ Svg.text_
                [ A.x (String.fromFloat (Geometry.side + 384 * s + offset))
                , A.y (String.fromFloat y)
                , A.fontSize symbolFont
                , A.fill redColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "middle"
                , A.dominantBaseline "middle"
                , HAttr.attribute "data-end-symbol" "plus"
                ]
                [ Svg.text "＋" ]
            , Svg.text_
                [ A.x (String.fromFloat (Geometry.side - offset))
                , A.y (String.fromFloat y)
                , A.fontSize symbolFont
                , A.fill blueColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "middle"
                , A.dominantBaseline "middle"
                , HAttr.attribute "data-end-symbol" "minus"
                ]
                [ Svg.text "－" ]
            ]


pointsLayer : Orientation -> Float -> Measurement -> Svg.Svg msg
pointsLayer o s m =
    Svg.g
        [ A.transform (pointTransform o s)
        , A.shapeRendering "crispEdges"
        ]
        [ Keyed.node "g" []
            (Array.toList m.rows
                |> List.map
                    (\row ->
                        ( String.fromInt row.index
                        , Lazy.lazy3 rowPathNode (1 / s) row.index row.path
                        )
                    )
            )
        ]


rowPathNode : Float -> Int -> String -> Svg.Svg msg
rowPathNode minWidth _ path =
    Svg.path
        [ A.d (Geometry.widenRowPath minWidth 1.0 path)
        , A.fill blackColor
        , A.stroke "none"
        ]
        []


rateLineVisual : Orientation -> Float -> RateLine -> Svg.Svg msg
rateLineVisual o s line =
    rateLineWithWidth o s "2" line


rateLineWithWidth : Orientation -> Float -> String -> RateLine -> Svg.Svg msg
rateLineWithWidth o s width line =
    let
        ( x1, y1 ) =
            Geometry.toScreen o s line.start

        ( x2, y2 ) =
            Geometry.toScreen o s line.end
    in
    Svg.line
        [ A.x1 (String.fromFloat x1)
        , A.y1 (String.fromFloat y1)
        , A.x2 (String.fromFloat x2)
        , A.y2 (String.fromFloat y2)
        , A.stroke lineRed
        , A.strokeWidth width
        ]
        []


rateLineLabel : Orientation -> Float -> Float -> RateLine -> Svg.Svg msg
rateLineLabel o s beats line =
    let
        ( x1, y1 ) =
            Geometry.toScreen o s line.start

        ( x2, y2 ) =
            Geometry.toScreen o s line.end

        label =
            RateLine.label line

        textWidth =
            labelWidth label

        boxWidth =
            textWidth + 6

        boxHeight =
            17

        plot =
            case o of
                Vertical ->
                    { left = Geometry.side
                    , top = Geometry.head
                    , right = Geometry.side + 384 * s
                    , bottom = Geometry.head + beats
                    }

                Horizontal ->
                    { left = 56
                    , top = Geometry.head + Geometry.side
                    , right = 56 + beats
                    , bottom = Geometry.head + Geometry.side + 384 * s
                    }

        minX =
            plot.left + 2

        maxX =
            max minX (plot.right - boxWidth - 2)

        minY =
            plot.top + 2

        maxY =
            max minY (plot.bottom - boxHeight - 2)

        boxX =
            clamp minX maxX ((x1 + x2) / 2 + 6)

        boxY =
            clamp minY maxY ((y1 + y2) / 2 - 16)
    in
    Svg.g []
        [ Svg.rect
            [ A.x (String.fromFloat boxX)
            , A.y (String.fromFloat boxY)
            , A.width (String.fromFloat boxWidth)
            , A.height (String.fromFloat boxHeight)
            , A.fill "#ffffff"
            , A.stroke lineRed
            , A.strokeWidth "0.5"
            ]
            []
        , Svg.text_
            [ A.x (String.fromFloat (boxX + 3))
            , A.y (String.fromFloat (boxY + 12))
            , A.fontSize "12"
            , A.fill blackColor
            , A.fontFamily "sans-serif"
            ]
            [ Svg.text label ]
        ]


labelWidth : String -> Float
labelWidth label =
    label
        |> String.toList
        |> List.map
            (\c ->
                if Char.toCode c > 255 then
                    12

                else
                    7
            )
        |> List.sum
        |> toFloat


rateLineExport : Orientation -> Float -> Float -> RateLine -> Svg.Svg msg
rateLineExport o s beats line =
    let
        ( x1, y1 ) =
            Geometry.toScreen o s line.start

        ( x2, y2 ) =
            Geometry.toScreen o s line.end
    in
    Svg.g []
        [ rateLineVisual o s line
        , handlePlain x1 y1
        , handlePlain x2 y2
        , rateLineLabel o s beats line
        ]


handlePlain : Float -> Float -> Svg.Svg msg
handlePlain x y =
    Svg.circle
        [ A.cx (String.fromFloat x)
        , A.cy (String.fromFloat y)
        , A.r "5"
        , A.fill lineRed
        , A.stroke "#ffffff"
        , A.strokeWidth "1.5"
        ]
        []


rateLineInteractive : Orientation -> Float -> Float -> Bool -> RateLine -> Svg.Svg Msg
rateLineInteractive o s beats selected line =
    let
        ( x1, y1 ) =
            Geometry.toScreen o s line.start

        ( x2, y2 ) =
            Geometry.toScreen o s line.end

        width =
            if selected then
                "3"

            else
                "1.5"

        handle isStart x y label =
            Svg.circle
                [ A.cx (String.fromFloat x)
                , A.cy (String.fromFloat y)
                , A.r "5"
                , A.fill lineRed
                , A.stroke "#ffffff"
                , A.strokeWidth "1.5"
                , HAttr.attribute "tabindex" "0"
                , HAttr.attribute "data-rate-handle" "true"
                , HAttr.attribute "role" "slider"
                , HAttr.attribute "aria-label" label
                , Svg.Events.on "keydown" (keyDecoder line.id isStart)
                ]
                []
    in
    Svg.g []
        [ rateLineWithWidth o s width line
        , handle True x1 y1 "測定線の始点"
        , handle False x2 y2 "測定線の終点"
        , rateLineLabel o s beats line
        ]


keyDecoder : Int -> Bool -> Json.Decode.Decoder Msg
keyDecoder id isStart =
    Json.Decode.map2
        (\key shift -> RateLineKey id isStart key shift)
        (Json.Decode.field "key" Json.Decode.string)
        (Json.Decode.field "shiftKey" Json.Decode.bool)
