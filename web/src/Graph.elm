module Graph exposing (view, exportView, pointTransform, errorText)

import Array
import Geometry
import Html
import Html.Attributes as Attr
import Svg
import Svg.Attributes as SAttr
import Svg.Keyed as Keyed
import Svg.Lazy as Lazy
import Types exposing (Measurement, Orientation(..), Point, RateLine, Settings)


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

        "file-invalid" ->
            "ファイルを読み込めませんでした。4 MB以下の生データ（.bin）を選んでください。"

        "too-many-rows" ->
            "375行を超えた行は描かれませんでした。"

        "row-header" ->
            "行ヘッダが 30 01 ではありません。"

        "row-trailer" ->
            "行の終わりが 1D 2F で始まりません。"

        "gs-unknown" ->
            "未知の GS 命令がありました。"

        _ ->
            code


pointTransform : Orientation -> Float -> String
pointTransform o s =
    case o of
        Vertical ->
            "matrix(" ++ String.fromFloat s ++ " 0 0 1 " ++ String.fromFloat Geometry.side ++ " " ++ String.fromFloat Geometry.head ++ ")"

        Horizontal ->
            "matrix(0 " ++ String.fromFloat s ++ " 1 0 56 " ++ String.fromFloat (Geometry.head + Geometry.side) ++ ")"


view : String -> Settings -> Measurement -> List RateLine -> Html.Html msg
view title settings m lines =
    svgWith id_ settings m lines title


id_ : String
id_ =
    "graph"


exportView : String -> Settings -> Measurement -> List RateLine -> Html.Html msg
exportView title settings m lines =
    let
        exportSettings =
            { settings | scale = 1.0 }
    in
    svgWith "export-graph" exportSettings m lines title


svgWith : String -> Settings -> Measurement -> List RateLine -> String -> Html.Html msg
svgWith id settings m lines title =
    let
        o =
            settings.orientation

        s =
            settings.scale

        w =
            Geometry.graphWidth o s

        h =
            Geometry.graphHeight o s

    in
    Svg.svg
        [ SAttr.id id
        , SAttr.width (String.fromFloat w)
        , SAttr.height (String.fromFloat h)
        , SAttr.viewBox ("0 0 " ++ String.fromFloat w ++ " " ++ String.fromFloat h)
        , SAttr.style "background:white;display:block"
        ]
        (titleText title m.condition ++ tickViews settings ++ [ pointsLayer settings m, rateLineLayer settings lines ])


titleText : String -> String -> List (Svg.Svg msg)
titleText title condition =
    [ Svg.text_
        [ SAttr.x "60"
        , SAttr.y "24"
        , SAttr.fontSize "16"
        , SAttr.fill "black"
        , SAttr.fontFamily "sans-serif"
        ]
        [ Svg.text title ]
    , Svg.text_
        [ SAttr.x "60"
        , SAttr.y "44"
        , SAttr.fontSize "13"
        , SAttr.fill "black"
        , SAttr.fontFamily "sans-serif"
        ]
        [ Svg.text condition ]
    ]


tickViews : Settings -> List (Svg.Svg msg)
tickViews settings =
    if settings.showTicks then
        sideTickViews settings.orientation settings.scale ++ endTickViews settings.orientation settings.scale

    else
        []


sideTickViews : Orientation -> Float -> List (Svg.Svg msg)
sideTickViews o s =
    Geometry.sideTicks
        |> List.concatMap
            (\( value, beat ) ->
                let
                    label =
                        "+" ++ String.fromInt value
                in
                case o of
                    Vertical ->
                        [ Svg.text_
                            [ SAttr.x "8"
                            , SAttr.y (String.fromFloat (Geometry.head + beat + 4))
                            , SAttr.fontSize "11"
                            , SAttr.fill "red"
                            , SAttr.fontFamily "sans-serif"
                            ]
                            [ Svg.text label ]
                        , Svg.text_
                            [ SAttr.x (String.fromFloat (Geometry.graphWidth o s - 24))
                            , SAttr.y (String.fromFloat (Geometry.head + beat + 4))
                            , SAttr.fontSize "11"
                            , SAttr.fill "blue"
                            , SAttr.fontFamily "sans-serif"
                            ]
                            [ Svg.text ("-" ++ String.fromInt value) ]
                        ]

                    Horizontal ->
                        [ Svg.text_
                            [ SAttr.x "8"
                            , SAttr.y (String.fromFloat (Geometry.head + Geometry.side + 4))
                            , SAttr.fontSize "11"
                            , SAttr.fill "red"
                            , SAttr.fontFamily "sans-serif"
                            ]
                            [ Svg.text label ]
                        , Svg.text_
                            [ SAttr.x "8"
                            , SAttr.y (String.fromFloat (Geometry.head + Geometry.side + 384 * s + 16))
                            , SAttr.fontSize "11"
                            , SAttr.fill "blue"
                            , SAttr.fontFamily "sans-serif"
                            ]
                            [ Svg.text ("-" ++ String.fromInt value) ]
                        ]
            )


endTickViews : Orientation -> Float -> List (Svg.Svg msg)
endTickViews o s =
    Geometry.endTicks
        |> List.map
            (\( value, column ) ->
                let
                    fill =
                        if value > 0 then
                            "red"

                        else if value < 0 then
                            "blue"

                        else
                            "black"

                    label =
                        if value > 0 then
                            "+" ++ String.fromInt value

                        else if value < 0 then
                            String.fromInt value

                        else
                            "0"
                in
                case o of
                    Vertical ->
                        Svg.text_
                            [ SAttr.x (String.fromFloat (Geometry.side + column * s - 4))
                            , SAttr.y (String.fromFloat (Geometry.head + 3000 + 18))
                            , SAttr.fontSize "11"
                            , SAttr.fill fill
                            , SAttr.fontFamily "sans-serif"
                            , SAttr.textAnchor "middle"
                            ]
                            [ Svg.text label ]

                    Horizontal ->
                        Svg.text_
                            [ SAttr.x (String.fromFloat (Geometry.head + Geometry.side + 3000 + 14))
                            , SAttr.y (String.fromFloat (Geometry.head + Geometry.side + column * s + 4))
                            , SAttr.fontSize "11"
                            , SAttr.fill fill
                            , SAttr.fontFamily "sans-serif"
                            ]
                            [ Svg.text label ]
            )


pointsLayer : Settings -> Measurement -> Svg.Svg msg
pointsLayer settings m =
    Svg.g
        [ SAttr.transform (pointTransform settings.orientation settings.scale)
        ]
        [ Keyed.node "g" []
            (Array.toList m.rows
                |> List.map
                    (\row ->
                        ( String.fromInt row.index
                        , Lazy.lazy2 rowPathNode row.index row.path
                        )
                    )
            )
        ]


rowPathNode : Int -> String -> Svg.Svg msg
rowPathNode _ path =
    Svg.path
        [ SAttr.d path
        , SAttr.fill "black"
        , SAttr.stroke "none"
        ]
        []


rateLineLayer : Settings -> List RateLine -> Svg.Svg msg
rateLineLayer settings lines =
    if settings.showRateLines then
        Svg.g []
            (List.map (rateLineNode settings.orientation settings.scale) lines)

    else
        Svg.g [] []


rateLineNode : Orientation -> Float -> RateLine -> Svg.Svg msg
rateLineNode o s line =
    let
        ( x1, y1 ) =
            Geometry.toScreen o s line.start

        ( x2, y2 ) =
            Geometry.toScreen o s line.end

        label =
            Geometry.formatRate line.start line.end

        ( lx, ly ) =
            ( (x1 + x2) / 2 + 6, (y1 + y2) / 2 - 6 )
    in
    Svg.g []
        [ Svg.line
            [ SAttr.x1 (String.fromFloat x1)
            , SAttr.y1 (String.fromFloat y1)
            , SAttr.x2 (String.fromFloat x2)
            , SAttr.y2 (String.fromFloat y2)
            , SAttr.stroke "red"
            , SAttr.strokeWidth "2"
            ]
            []
        , handle x1 y1
        , handle x2 y2
        , Svg.g []
            [ Svg.rect
                [ SAttr.x (String.fromFloat (lx - 4))
                , SAttr.y (String.fromFloat (ly - 14))
                , SAttr.width "90"
                , SAttr.height "16"
                , SAttr.fill "white"
                , SAttr.stroke "red"
                ]
                []
            , Svg.text_
                [ SAttr.x (String.fromFloat lx)
                , SAttr.y (String.fromFloat ly)
                , SAttr.fontSize "12"
                , SAttr.fill "black"
                , SAttr.fontFamily "sans-serif"
                ]
                [ Svg.text label ]
            ]
        ]


handle : Float -> Float -> Svg.Svg msg
handle x y =
    Svg.circle
        [ SAttr.cx (String.fromFloat x)
        , SAttr.cy (String.fromFloat y)
        , SAttr.r "5"
        , SAttr.fill "red"
        , SAttr.stroke "white"
        , SAttr.strokeWidth "1.5"
        ]
        []
