module Geometry exposing
    ( side
    , head
    , tail
    , maxBeat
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
    , rowPath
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


maxBeat : Float
maxBeat =
    3000


maxColumn : Float
maxColumn =
    384


graphWidth : Orientation -> Float -> Float
graphWidth o s =
    case o of
        Vertical ->
            384 * s + 64

        Horizontal ->
            56 + 3000 + tail


graphHeight : Orientation -> Float -> Float
graphHeight o s =
    case o of
        Vertical ->
            head + 3000 + tail

        Horizontal ->
            head + side + 384 * s + 32


toScreen : Orientation -> Float -> Point -> ( Float, Float )
toScreen o s p =
    case o of
        Vertical ->
            ( side + p.column * s, head + p.beat )

        Horizontal ->
            ( 56 + p.beat, head + side + p.column * s )


fromScreen : Orientation -> Float -> Float -> Float -> Point
fromScreen o s x y =
    case o of
        Vertical ->
            { beat = clamp 0 maxBeat (y - head)
            , column = clamp 0 maxColumn ((x - side) / s)
            }

        Horizontal ->
            { beat = clamp 0 maxBeat (x - 56)
            , column = clamp 0 maxColumn ((y - head - side) / s)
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
                rate a b
        in
        if r > 0 then
            "+" ++ String.fromFloat (roundTo1 r) ++ " 秒/日"

        else if r < 0 then
            String.fromFloat (roundTo1 r) ++ " 秒/日"

        else
            "0.0 秒/日"


roundTo1 : Float -> Float
roundTo1 x =
    toFloat (round (x * 10)) / 10


clampPoint : Point -> Point
clampPoint p =
    { beat = clamp 0 maxBeat p.beat
    , column = clamp 0 maxColumn p.column
    }


{-| 側面目盛り: (値, beat位置). 正側は column 0 外側、負側は column 384 外側。
-}
sideTicks : List ( Int, Float )
sideTicks =
    let
        values =
            [ 60, 55, 50, 45, 40, 35, 30, 25, 20 ] ++ List.range 19 8
    in
    List.map (\v -> ( v, 21600 / toFloat v )) values


{-| 終端目盛り: (値, column位置, 正/負). 0 は黒、それ以外は正=赤・負=青。
-}
endTicks : List ( Int, Float )
endTicks =
    List.concatMap
        (\v ->
            if v == 0 then
                [ ( 0, 192 ) ]

            else
                [ ( v, 192 - 25 * toFloat v ), ( -v, 192 + 25 * toFloat v ) ]
        )
        (List.range 0 7)


{-| 行バイト列 (384バイト) を、論理座標 (column, beat) の path にする。
連続する打点は1つの矩形にまとめる。-}
rowPath : Int -> List Int -> String
rowPath rowIndex bytes =
    let
        points : List ( Int, Int )
        points =
            List.concatMap
                (\( column, byte ) ->
                    List.filterMap
                        (\bit ->
                            if Bitwise.and byte (Bitwise.shiftRightBy bit 0x80) /= 0 then
                                Just ( column, rowIndex * 8 + bit )

                            else
                                Nothing
                        )
                        (List.range 0 7)
                )
                (List.indexedMap (\i b -> ( i, b )) bytes)

        -- points は column 昇順・beat 昇順。連続 beat を矩形にまとめる。
        runs : List ( Int, Int, Int )
        runs =
            List.foldl
                (\( c, b ) acc ->
                    case acc of
                        ( c2, b1, b2 ) :: rest ->
                            if c == c2 && b == b2 + 1 then
                                ( c, b1, b ) :: rest

                            else
                                ( c, b, b ) :: acc

                        [] ->
                            [ ( c, b, b ) ]
                )
                []
                points
    in
    runs
        |> List.map (\( c, b1, b2 ) -> "M" ++ String.fromInt c ++ " " ++ String.fromInt b1 ++ "h1v" ++ String.fromInt (b2 - b1 + 1))
        |> String.join " "
