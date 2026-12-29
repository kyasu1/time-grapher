module Geometry exposing
    ( side
    , head
    , tail
    , maxColumn
    , graphWidth
    , graphHeight
    , toScreen
    , fromScreen
    , rate
    , formatRate
    , clampPoint
    , sideTicks
    , endTicks
    , rowPoints
    , rowPath
    , widenRowPath
    , bitSet
    )

import Bitwise
import Types exposing (Orientation(..), Point)


side : Float
side =
    32


head : Float
head =
    48


tail : Float
tail =
    28


maxColumn : Float
maxColumn =
    384


graphWidth : Orientation -> Float -> Float -> Float
graphWidth o s beats =
    case o of
        Vertical ->
            384 * s + 64

        Horizontal ->
            56 + beats + tail


graphHeight : Orientation -> Float -> Float -> Float
graphHeight o s beats =
    case o of
        Vertical ->
            head + beats + tail

        Horizontal ->
            head + side + 384 * s + 32


toScreen : Orientation -> Float -> Point -> ( Float, Float )
toScreen o s p =
    case o of
        Vertical ->
            ( side + (maxColumn - p.column) * s, head + p.beat )

        Horizontal ->
            ( 56 + p.beat, head + side + p.column * s )


fromScreen : Orientation -> Float -> Float -> Float -> Float -> Point
fromScreen o s beats x y =
    case o of
        Vertical ->
            clampPoint beats
                { beat = y - head
                , column = maxColumn - (x - side) / s
                }

        Horizontal ->
            clampPoint beats
                { beat = x - 56
                , column = (y - head - side) / s
                }


rate : Point -> Point -> Float
rate a b =
    let
        dBeat =
            b.beat - a.beat
    in
    if dBeat == 0 then
        0

    else
        -120 * (b.column - a.column) / dBeat


formatRate : Point -> Point -> String
formatRate a b =
    if abs (b.beat - a.beat) < 8 then
        "—"

    else
        let
            r =
                roundTo1 (rate a b)
        in
        if r > 0 then
            "+" ++ formatOneDecimal r ++ " 秒/日"

        else if r < 0 then
            formatOneDecimal r ++ " 秒/日"

        else
            "0.0 秒/日"


roundTo1 : Float -> Float
roundTo1 x =
    toFloat (round (x * 10)) / 10


formatOneDecimal : Float -> String
formatOneDecimal x =
    let
        scaled =
            round (abs x * 10)

        sign =
            if x < 0 then
                "-"

            else
                ""
    in
    sign ++ String.fromInt (scaled // 10) ++ "." ++ String.fromInt (modBy 10 scaled)


clampPoint : Float -> Point -> Point
clampPoint beats p =
    { beat = clamp 0 beats p.beat
    , column = clamp 0 maxColumn p.column
    }


{-| 側面目盛り: (値, beat位置)。正側は column 0 外側、負側は column 384 外側。 -}
sideTicks : Float -> List ( Int, Float )
sideTicks beats =
    let
        values =
            [ 60, 55, 50, 45, 40, 35, 30, 25, 20 ] ++ (List.range 8 19 |> List.reverse)
    in
    List.map (\v -> ( v, 21600 / toFloat v )) values
        |> List.filter (\( _, beat ) -> beat <= beats)


{-| 終端目盛り: (値, column位置)。0 は黒、それ以外は正=赤・負=青。 -}
endTicks : Float -> List ( Int, Float )
endTicks beats =
    let
        spacing =
            beats / 120
    in
    List.concatMap
        (\v ->
            if v == 0 then
                [ ( 0, 192 ) ]

            else
                [ ( v, 192 - spacing * toFloat v ), ( -v, 192 + spacing * toFloat v ) ]
        )
        (List.range 0 7)


{-| byte の bit (0 = 最上位ビット) が立っているか。 -}
bitSet : Int -> Int -> Bool
bitSet byte bit =
    Bitwise.and byte (Bitwise.shiftRightBy bit 0x80) /= 0


{-| 行の全打点を論理座標 (beat, column) にする。 -}
rowPoints : Int -> List Int -> List Point
rowPoints rowIndex bytes =
    List.concatMap
        (\( column, byte ) ->
            List.filterMap
                (\bit ->
                    if Bitwise.and byte (Bitwise.shiftRightBy bit 0x80) /= 0 then
                        Just { beat = toFloat (rowIndex * 8 + bit), column = toFloat column }

                    else
                        Nothing
                )
                (List.range 0 7)
        )
        (List.indexedMap (\i b -> ( i, b )) bytes)


{-| 行バイト列 (384バイト) を論理座標の path にする。
短軸方向（column）に連続する点は1つの矩形にまとめる。 -}
rowPath : Int -> List Int -> String
rowPath rowIndex bytes =
    List.concatMap
        (\bit ->
            let
                columns =
                    List.filterMap
                        (\( column, byte ) ->
                            if Bitwise.and byte (Bitwise.shiftRightBy bit 0x80) /= 0 then
                                Just column

                            else
                                Nothing
                        )
                        (List.indexedMap (\i b -> ( i, b )) bytes)

                beat =
                    rowIndex * 8 + bit
            in
            runs columns
                |> List.map
                    (\( c1, c2 ) ->
                        let
                            width =
                                c2 - c1 + 1
                        in
                        "M" ++ String.fromInt c1 ++ " " ++ String.fromInt beat ++ "h" ++ String.fromInt width ++ "v1h-" ++ String.fromInt width ++ "z"
                    )
        )
        (List.range 0 7)
    |> String.join ""


{-| 各行の矩形の幅・高さを、指定した論理サイズ以上に広げる。
縮小時や印刷で1画素未満になって点が消えるのを防ぐ。
幅・高さとも1以下なら何もしない（1倍のpathは変えない）。 -}
widenRowPath : Float -> Float -> String -> String
widenRowPath minWidth minHeight path =
    if (minWidth <= 1 && minHeight <= 1) || String.isEmpty path then
        path

    else
        String.split "M" path
            |> List.filter (not << String.isEmpty)
            |> List.map (widenPathSegment minWidth minHeight)
            |> String.join ""


widenPathSegment : Float -> Float -> String -> String
widenPathSegment minWidth minHeight segment =
    case String.split "h" segment of
        first :: second :: _ ->
            let
                widthText =
                    case String.split "v" second of
                        widthPart :: _ ->
                            widthPart

                        [] ->
                            ""
            in
            case String.toFloat widthText of
                Just width ->
                    let
                        widenWidth =
                            width < minWidth

                        widenHeight =
                            minHeight > 1
                    in
                    if not widenWidth && not widenHeight then
                        "M" ++ segment

                    else
                        let
                            widenedWidth =
                                if widenWidth then
                                    String.fromFloat minWidth

                                else
                                    widthText

                            widenedHeight =
                                if widenHeight then
                                    String.fromFloat minHeight

                                else
                                    "1"
                        in
                        "M"
                            ++ first
                            ++ "h"
                            ++ widenedWidth
                            ++ "v"
                            ++ widenedHeight
                            ++ "h-"
                            ++ widenedWidth
                            ++ "z"

                Nothing ->
                    "M" ++ segment

        _ ->
            "M" ++ segment


runs : List Int -> List ( Int, Int )
runs columns =
    let
        step c acc =
            case acc of
                ( start, end ) :: rest ->
                    if c == end + 1 then
                        ( start, c ) :: rest

                    else
                        ( c, c ) :: acc

                [] ->
                    [ ( c, c ) ]
    in
    List.foldl step [] columns
        |> List.reverse
