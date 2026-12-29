module PrintGraph exposing (view)

import Array
import Geometry
import Html.Attributes as HAttr
import RateLine
import Svg
import Svg.Attributes as A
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


ptToMm : Float -> Float
ptToMm pt =
    pt * 25.4 / 72


titleFont : Float
titleFont =
    ptToMm 9.5


conditionFont : Float
conditionFont =
    ptToMm 8.5


sideFont : Float
sideFont =
    ptToMm 6.5


endFont : Float
endFont =
    ptToMm 5.5


rateFont : Float
rateFont =
    ptToMm 6.5


symbolFont : Float
symbolFont =
    ptToMm 7.5


triSize : Float
triSize =
    2.0


triHalf : Float
triHalf =
    1.25


endTriSize : Float
endTriSize =
    1.8



labelGap : Float
labelGap =
    0.8


type alias Layout =
    { orientation : Orientation
    , width : Float
    , height : Float
    , plotLeft : Float
    , plotTop : Float
    , plotWidth : Float
    , plotHeight : Float
    , unit : Float
    , beats : Float
    }


verticalLayout : Float -> Layout
verticalLayout beats =
    let
        width =
            62

        height =
            270

        top =
            14

        bottom =
            10

        plotHeight =
            height - top - bottom

        unit =
            plotHeight / beats

        plotWidth =
            384 * unit

        plotLeft =
            (width - plotWidth) / 2
    in
    { orientation = Vertical
    , width = width
    , height = height
    , plotLeft = plotLeft
    , plotTop = top
    , plotWidth = plotWidth
    , plotHeight = plotHeight
    , unit = unit
    , beats = beats
    }


horizontalLayout : Float -> Layout
horizontalLayout beats =
    let
        width =
            277

        left =
            12

        right =
            9

        unit =
            (width - left - right) / beats

        plotWidth =
            beats * unit

        plotHeight =
            384 * unit

        top =
            17

        sideOffsetMm =
            triSize + labelGap + sideFont / 2

        height =
            top + plotHeight + sideOffsetMm + sideFont / 2 + 1.2
    in
    { orientation = Horizontal
    , width = width
    , height = height
    , plotLeft = left
    , plotTop = top
    , plotWidth = plotWidth
    , plotHeight = plotHeight
    , unit = unit
    , beats = beats
    }


layoutFor : Settings -> Float -> Layout
layoutFor settings beats =
    case settings.orientation of
        Vertical ->
            verticalLayout beats

        Horizontal ->
            horizontalLayout beats


view : String -> Settings -> Measurement -> List RateLine -> Bool -> Svg.Svg msg
view title settings measurement lines sevenBeat =
    let
        layout =
            layoutFor settings measurement.beats
    in
    Svg.svg
        [ A.id "print-graph"
        , A.width (String.fromFloat layout.width ++ "mm")
        , A.height (String.fromFloat layout.height ++ "mm")
        , A.viewBox ("0 0 " ++ String.fromFloat layout.width ++ " " ++ String.fromFloat layout.height)
        , A.style "background:white"
        ]
        ([ Svg.rect
            [ A.x "0"
            , A.y "0"
            , A.width (String.fromFloat layout.width)
            , A.height (String.fromFloat layout.height)
            , A.fill "#ffffff"
            ]
            []
         , titleText title measurement sevenBeat layout
         ]
            ++ sideTickMarkers layout
            ++ endTickMarkers layout
            ++ (if settings.showTicks then
                    axisLabels layout
                        ++ sideTickLabels layout
                        ++ endTickLabels layout
                        ++ endSymbols layout

                else
                    []
               )
            ++ [ pointsLayer layout measurement ]
            ++ (if settings.showRateLines then
                    List.map (rateLineView layout) lines

                else
                    []
               )
        )


conditionMargin : Float
conditionMargin =
    1.5


conditionFontSize : Layout -> Measurement -> Bool -> Float
conditionFontSize layout measurement sevenBeat =
    if sevenBeat then
        TextFit.fitFontSize conditionFont (layout.width - 2 * conditionMargin) measurement.condition

    else
        conditionFont


titleText : String -> Measurement -> Bool -> Layout -> Svg.Svg msg
titleText title measurement sevenBeat layout =
    Svg.g []
        [ Svg.text_
            [ A.x (String.fromFloat conditionMargin)
            , A.y "4.3"
            , A.fontSize (String.fromFloat titleFont)
            , A.fill blackColor
            , A.fontFamily "sans-serif"
            , A.xmlSpace "preserve"
            , HAttr.attribute "data-print-kind" "title"
            ]
            [ Svg.text title ]
        , Svg.text_
            [ A.x (String.fromFloat conditionMargin)
            , A.y "9.2"
            , A.fontSize (String.fromFloat (conditionFontSize layout measurement sevenBeat))
            , A.fill blackColor
            , A.fontFamily "sans-serif"
            , A.xmlSpace "preserve"
            , HAttr.attribute "data-print-kind" "condition"
            ]
            [ Svg.text measurement.condition ]
        ]


pointPos : Layout -> Point -> ( Float, Float )
pointPos layout point =
    case layout.orientation of
        Vertical ->
            ( layout.plotLeft + (384 - point.column) * layout.unit
            , layout.plotTop + point.beat * layout.unit
            )

        Horizontal ->
            ( layout.plotLeft + point.beat * layout.unit
            , layout.plotTop + point.column * layout.unit
            )


printPointTransform : Layout -> String
printPointTransform layout =
    let
        u =
            String.fromFloat layout.unit
    in
    case layout.orientation of
        Vertical ->
            "matrix("
                ++ String.fromFloat (-layout.unit)
                ++ " 0 0 "
                ++ u
                ++ " "
                ++ String.fromFloat (layout.plotLeft + 384 * layout.unit)
                ++ " "
                ++ String.fromFloat layout.plotTop
                ++ ")"

        Horizontal ->
            "matrix(0 " ++ u ++ " " ++ u ++ " 0 " ++ String.fromFloat layout.plotLeft ++ " " ++ String.fromFloat layout.plotTop ++ ")"


pointsLayer : Layout -> Measurement -> Svg.Svg msg
pointsLayer layout measurement =
    let
        minSize =
            ((25.4 / 300) * 1.1) / layout.unit
    in
    Svg.g
        [ A.transform (printPointTransform layout)
        , A.shapeRendering "crispEdges"
        ]
        [ Keyed.node "g" []
            (Array.toList measurement.rows
                |> List.map
                    (\row ->
                        ( String.fromInt row.index
                        , Lazy.lazy3 rowPointNode minSize row.index row.path
                        )
                    )
            )
        ]


rowPointNode : Float -> Int -> String -> Svg.Svg msg
rowPointNode minSize _ path =
    Svg.path
        [ A.d (Geometry.widenRowPath minSize minSize path)
        , A.fill blackColor
        , A.stroke "none"
        ]
        []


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


sideTickMarkers : Layout -> List (Svg.Svg msg)
sideTickMarkers layout =
    List.concatMap
        (\( _, beat ) ->
            let
                ( rightX, rightY ) =
                    pointPos layout { beat = beat, column = 0 }

                ( leftX, leftY ) =
                    pointPos layout { beat = beat, column = 384 }

                positive =
                    case layout.orientation of
                        Vertical ->
                            triangle
                                [ ( rightX, rightY )
                                , ( rightX + triSize, rightY - triHalf )
                                , ( rightX + triSize, rightY + triHalf )
                                ]
                                redColor

                        Horizontal ->
                            triangle
                                [ ( rightX, rightY )
                                , ( rightX - triHalf, rightY - triSize )
                                , ( rightX + triHalf, rightY - triSize )
                                ]
                                redColor

                negative =
                    case layout.orientation of
                        Vertical ->
                            triangle
                                [ ( leftX, leftY )
                                , ( leftX - triSize, leftY - triHalf )
                                , ( leftX - triSize, leftY + triHalf )
                                ]
                                blueColor

                        Horizontal ->
                            triangle
                                [ ( leftX, leftY )
                                , ( leftX - triHalf, leftY + triSize )
                                , ( leftX + triHalf, leftY + triSize )
                                ]
                                blueColor
            in
            [ positive, negative ]
        )
        (Geometry.sideTicks layout.beats)


endTickMarkers : Layout -> List (Svg.Svg msg)
endTickMarkers layout =
    List.map
        (\( value, column ) ->
            let
                ( x, y ) =
                    pointPos layout { beat = layout.beats, column = column }

                color =
                    tickColor value
            in
            case layout.orientation of
                Vertical ->
                    printEndTickLine x y x (y + endTriSize) color

                Horizontal ->
                    printEndTickLine x y (x + endTriSize) y color
        )
        (Geometry.endTicks layout.beats)


printEndTickLine : Float -> Float -> Float -> Float -> String -> Svg.Svg msg
printEndTickLine x1 y1 x2 y2 color =
    Svg.line
        [ A.x1 (String.fromFloat x1)
        , A.y1 (String.fromFloat y1)
        , A.x2 (String.fromFloat x2)
        , A.y2 (String.fromFloat y2)
        , A.stroke color
        , A.strokeWidth "0.3"
        , A.strokeLinecap "butt"
        , HAttr.attribute "data-end-tick" "true"
        ]
        []


sideOffset : Float
sideOffset =
    triSize + labelGap + sideFont / 2


horizontalTopLabelY : Layout -> Float
horizontalTopLabelY layout =
    layout.plotTop - sideOffset


horizontalBottomLabelY : Layout -> Float
horizontalBottomLabelY layout =
    layout.plotTop + layout.plotHeight + sideOffset


axisLabels : Layout -> List (Svg.Svg msg)
axisLabels layout =
    case layout.orientation of
        Horizontal ->
            [ Svg.text_
                [ A.x "1.5"
                , A.y (String.fromFloat (horizontalTopLabelY layout))
                , A.fontSize (String.fromFloat sideFont)
                , A.fill redColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "start"
                , A.dominantBaseline "middle"
                , HAttr.attribute "data-print-kind" "side"
                ]
                [ Svg.text "日差＋" ]
            , Svg.text_
                [ A.x "1.5"
                , A.y (String.fromFloat (horizontalBottomLabelY layout))
                , A.fontSize (String.fromFloat sideFont)
                , A.fill blueColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "start"
                , A.dominantBaseline "middle"
                , HAttr.attribute "data-print-kind" "side"
                ]
                [ Svg.text "日差－" ]
            ]

        Vertical ->
            let
                plotRight =
                    layout.plotLeft + layout.plotWidth
            in
            [ Svg.text_
                [ A.x (String.fromFloat ((plotRight + layout.width) / 2))
                , A.y "12.2"
                , A.fontSize (String.fromFloat sideFont)
                , A.fill redColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "middle"
                , A.dominantBaseline "middle"
                , HAttr.attribute "data-print-kind" "side"
                ]
                [ Svg.text "＋" ]
            , Svg.text_
                [ A.x (String.fromFloat (layout.plotLeft / 2))
                , A.y "12.2"
                , A.fontSize (String.fromFloat sideFont)
                , A.fill blueColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "middle"
                , A.dominantBaseline "middle"
                , HAttr.attribute "data-print-kind" "side"
                ]
                [ Svg.text "－" ]
            ]


sideTickLabels : Layout -> List (Svg.Svg msg)
sideTickLabels layout =
    case layout.orientation of
        Horizontal ->
            let
                kept =
                    keptSideLabelsHorizontal layout
            in
            List.concatMap
                (\( value, beat ) ->
                    let
                        x =
                            layout.plotLeft + beat * layout.unit

                        plusLabel =
                            "+" ++ String.fromInt value

                        minusLabel =
                            "-" ++ String.fromInt value
                    in
                    [ Svg.text_
                        [ A.x (String.fromFloat x)
                        , A.y (String.fromFloat (horizontalTopLabelY layout))
                        , A.fontSize (String.fromFloat sideFont)
                        , A.fill redColor
                        , A.fontFamily "sans-serif"
                        , A.textAnchor "middle"
                        , A.dominantBaseline "middle"
                        , HAttr.attribute "data-print-kind" "side"
                        ]
                        [ Svg.text plusLabel ]
                    , Svg.text_
                        [ A.x (String.fromFloat x)
                        , A.y (String.fromFloat (horizontalBottomLabelY layout))
                        , A.fontSize (String.fromFloat sideFont)
                        , A.fill blueColor
                        , A.fontFamily "sans-serif"
                        , A.textAnchor "middle"
                        , A.dominantBaseline "middle"
                        , HAttr.attribute "data-print-kind" "side"
                        ]
                        [ Svg.text minusLabel ]
                    ]
                )
                kept

        Vertical ->
            let
                plotRight =
                    layout.plotLeft + layout.plotWidth

                kept =
                    keptSideLabelsVertical layout
            in
            List.concatMap
                (\( value, beat ) ->
                    let
                        y =
                            layout.plotTop + beat * layout.unit
                    in
                    [ Svg.text_
                        [ A.x (String.fromFloat (plotRight + triSize + labelGap))
                        , A.y (String.fromFloat y)
                        , A.fontSize (String.fromFloat sideFont)
                        , A.fill redColor
                        , A.fontFamily "sans-serif"
                        , A.textAnchor "start"
                        , A.dominantBaseline "middle"
                        , HAttr.attribute "data-print-kind" "side"
                        ]
                        [ Svg.text ("+" ++ String.fromInt value) ]
                    , Svg.text_
                        [ A.x (String.fromFloat (layout.plotLeft - triSize - labelGap))
                        , A.y (String.fromFloat y)
                        , A.fontSize (String.fromFloat sideFont)
                        , A.fill blueColor
                        , A.fontFamily "sans-serif"
                        , A.textAnchor "end"
                        , A.dominantBaseline "middle"
                        , HAttr.attribute "data-print-kind" "side"
                        ]
                        [ Svg.text ("-" ++ String.fromInt value) ]
                    ]
                )
                kept


{-| 横表示の側面ラベルは重なるものを間引く。 -}
keptSideLabelsHorizontal : Layout -> List ( Int, Float )
keptSideLabelsHorizontal layout =
    let
        step item ( kept, previous ) =
            let
                ( value, beat ) =
                    item

                x =
                    layout.plotLeft + beat * layout.unit

                halfWidth =
                    estimateTextWidth sideFont ("+" ++ String.fromInt value) / 2
            in
            case previous of
                Nothing ->
                    ( item :: kept, Just ( x, halfWidth ) )

                Just ( prevX, prevHalf ) ->
                    if x - halfWidth >= prevX + prevHalf + 0.5 then
                        ( item :: kept, Just ( x, halfWidth ) )

                    else
                        ( kept, previous )
    in
    List.foldl step ( [], Nothing ) (Geometry.sideTicks layout.beats)
        |> Tuple.first
        |> List.reverse


{-| 縦表示の側面ラベルも高さが重なるものを間引く。 -}
keptSideLabelsVertical : Layout -> List ( Int, Float )
keptSideLabelsVertical layout =
    let
        halfHeight =
            sideFont * 0.55

        step item ( kept, previous ) =
            let
                ( _, beat ) =
                    item

                y =
                    layout.plotTop + beat * layout.unit
            in
            case previous of
                Nothing ->
                    ( item :: kept, Just ( y, halfHeight ) )

                Just ( prevY, prevHalf ) ->
                    if y - halfHeight >= prevY + prevHalf + 0.35 then
                        ( item :: kept, Just ( y, halfHeight ) )

                    else
                        ( kept, previous )
    in
    List.foldl step ( [], Nothing ) (Geometry.sideTicks layout.beats)
        |> Tuple.first
        |> List.reverse


endTickLabels : Layout -> List (Svg.Svg msg)
endTickLabels layout =
    case layout.orientation of
        Vertical ->
            Geometry.endTicks layout.beats
                |> List.map
                    (\( value, column ) ->
                        let
                            ( x, y ) =
                                pointPos layout { beat = layout.beats, column = column }

                            fill =
                                tickColor value
                        in
                        Svg.text_
                            [ A.x (String.fromFloat x)
                            , A.y (String.fromFloat (y + endTriSize + labelGap + endFont / 2))
                            , A.fontSize (String.fromFloat endFont)
                            , A.fill fill
                            , A.fontFamily "sans-serif"
                            , A.textAnchor "middle"
                            , A.dominantBaseline "middle"
                            , HAttr.attribute "data-print-kind" "end"
                            , HAttr.attribute "data-end-label" "true"
                            ]
                            [ Svg.text (tickLabel value) ]
                    )

        Horizontal ->
            Geometry.endTicks layout.beats
                |> List.map
                    (\( value, column ) ->
                        let
                            ( x, y ) =
                                pointPos layout { beat = layout.beats, column = column }

                            fill =
                                tickColor value
                        in
                        Svg.text_
                            [ A.x (String.fromFloat (x + endTriSize + labelGap))
                            , A.y (String.fromFloat y)
                            , A.fontSize (String.fromFloat endFont)
                            , A.fill fill
                            , A.fontFamily "sans-serif"
                            , A.textAnchor "start"
                            , A.dominantBaseline "middle"
                            , HAttr.attribute "data-print-kind" "end"
                            , HAttr.attribute "data-end-label" "true"
                            ]
                            [ Svg.text (tickLabel value) ]
                    )


endSymbols : Layout -> List (Svg.Svg msg)
endSymbols layout =
    case layout.orientation of
        Horizontal ->
            let
                x =
                    layout.plotLeft + layout.plotWidth + endTriSize + labelGap

                topY =
                    layout.plotTop - (symbolFont / 2 + 0.4)

                bottomY =
                    layout.plotTop + layout.plotHeight + symbolFont / 2 + 0.4
            in
            [ Svg.text_
                [ A.x (String.fromFloat x)
                , A.y (String.fromFloat topY)
                , A.fontSize (String.fromFloat symbolFont)
                , A.fill redColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "start"
                , A.dominantBaseline "middle"
                , HAttr.attribute "data-print-kind" "end-symbol"
                , HAttr.attribute "data-end-symbol" "plus"
                ]
                [ Svg.text "＋" ]
            , Svg.text_
                [ A.x (String.fromFloat x)
                , A.y (String.fromFloat bottomY)
                , A.fontSize (String.fromFloat symbolFont)
                , A.fill blueColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "start"
                , A.dominantBaseline "middle"
                , HAttr.attribute "data-print-kind" "end-symbol"
                , HAttr.attribute "data-end-symbol" "minus"
                ]
                [ Svg.text "－" ]
            ]

        Vertical ->
            let
                y =
                    layout.plotTop + layout.plotHeight + endTriSize + labelGap + endFont / 2

                rightX =
                    layout.plotLeft + layout.plotWidth + symbolFont / 2 + 0.4

                leftX =
                    layout.plotLeft - symbolFont / 2 - 0.4
            in
            [ Svg.text_
                [ A.x (String.fromFloat rightX)
                , A.y (String.fromFloat y)
                , A.fontSize (String.fromFloat symbolFont)
                , A.fill redColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "middle"
                , A.dominantBaseline "middle"
                , HAttr.attribute "data-print-kind" "end-symbol"
                , HAttr.attribute "data-end-symbol" "plus"
                ]
                [ Svg.text "＋" ]
            , Svg.text_
                [ A.x (String.fromFloat leftX)
                , A.y (String.fromFloat y)
                , A.fontSize (String.fromFloat symbolFont)
                , A.fill blueColor
                , A.fontFamily "sans-serif"
                , A.textAnchor "middle"
                , A.dominantBaseline "middle"
                , HAttr.attribute "data-print-kind" "end-symbol"
                , HAttr.attribute "data-end-symbol" "minus"
                ]
                [ Svg.text "－" ]
            ]


tickColor : Int -> String
tickColor value =
    if value > 0 then
        redColor

    else if value < 0 then
        blueColor

    else
        blackColor


tickLabel : Int -> String
tickLabel value =
    String.fromInt (abs value)


estimateTextWidth : Float -> String -> Float
estimateTextWidth fontSize text =
    text
        |> String.toList
        |> List.map
            (\c ->
                if Char.toCode c > 255 then
                    fontSize

                else if c == ' ' then
                    fontSize * 0.3

                else if c == '+' || c == '-' || c == '.' || c == ',' then
                    fontSize * 0.55

                else
                    fontSize * 0.6
            )
        |> List.sum


rateLineView : Layout -> RateLine -> Svg.Svg msg
rateLineView layout line =
    let
        ( x1, y1 ) =
            pointPos layout line.start

        ( x2, y2 ) =
            pointPos layout line.end

        label =
            RateLine.label line

        boxWidth =
            estimateTextWidth rateFont label + 1.0

        boxHeight =
            rateFont + 0.7

        desiredX =
            (x1 + x2) / 2 + 1.5

        desiredY =
            (y1 + y2) / 2 - boxHeight - 0.8

        minX =
            layout.plotLeft + 0.3

        maxX =
            max minX (layout.plotLeft + layout.plotWidth - boxWidth - 0.3)

        minY =
            layout.plotTop + 0.3

        maxY =
            max minY (layout.plotTop + layout.plotHeight - boxHeight - 0.3)

        boxX =
            clamp minX maxX desiredX

        boxY =
            clamp minY maxY desiredY
    in
    Svg.g []
        [ Svg.line
            [ A.x1 (String.fromFloat x1)
            , A.y1 (String.fromFloat y1)
            , A.x2 (String.fromFloat x2)
            , A.y2 (String.fromFloat y2)
            , A.stroke lineRed
            , A.strokeWidth "0.35"
            ]
            []
        , Svg.circle
            [ A.cx (String.fromFloat x1)
            , A.cy (String.fromFloat y1)
            , A.r "0.75"
            , A.fill lineRed
            , A.stroke "#ffffff"
            , A.strokeWidth "0.25"
            ]
            []
        , Svg.circle
            [ A.cx (String.fromFloat x2)
            , A.cy (String.fromFloat y2)
            , A.r "0.75"
            , A.fill lineRed
            , A.stroke "#ffffff"
            , A.strokeWidth "0.25"
            ]
            []
        , Svg.rect
            [ A.x (String.fromFloat boxX)
            , A.y (String.fromFloat boxY)
            , A.width (String.fromFloat boxWidth)
            , A.height (String.fromFloat boxHeight)
            , A.fill "#ffffff"
            , A.stroke lineRed
            , A.strokeWidth "0.15"
            ]
            []
        , Svg.text_
            [ A.x (String.fromFloat (boxX + 0.5))
            , A.y (String.fromFloat (boxY + boxHeight / 2))
            , A.fontSize (String.fromFloat rateFont)
            , A.fill blackColor
            , A.fontFamily "sans-serif"
            , A.textAnchor "start"
            , A.dominantBaseline "middle"
            , HAttr.attribute "data-print-kind" "rate"
            ]
            [ Svg.text label ]
        ]

