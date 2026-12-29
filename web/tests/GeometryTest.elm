module GeometryTest exposing (suite)

import Expect
import Geometry
import Test exposing (Test)
import Types exposing (Orientation(..), Point)


bytesWith : Int -> Int -> List Int
bytesWith column byte =
    List.repeat column 0 ++ [ byte ] ++ List.repeat (383 - column) 0


suite : Test
suite =
    Test.describe "Geometry"
        [ Test.test "縦向きの幅" <|
            \_ -> Expect.equal 448 (Geometry.graphWidth Vertical 1.0 3000)
        , Test.test "横向きの高さ" <|
            \_ -> Expect.equal 496 (Geometry.graphHeight Horizontal 1.0 3000)
        , Test.test "横向きの幅と縦向きの高さ" <|
            \_ ->
                Expect.equal ( 3084, 3076 )
                    ( Geometry.graphWidth Horizontal 1.0 3000, Geometry.graphHeight Vertical 1.0 3000 )
        , Test.test "倍率0.5で短軸が半分" <|
            \_ -> Expect.equal 256 (Geometry.graphWidth Vertical 0.5 3000)
        , Test.test "列0の0x80は (beat 0, column 0)" <|
            \_ ->
                Geometry.rowPoints 0 (bytesWith 0 0x80)
                    |> Expect.equal [ { beat = 0, column = 0 } ]
        , Test.test "列0の0x01は (beat 7, column 0)" <|
            \_ ->
                Geometry.rowPoints 0 (bytesWith 0 0x01)
                    |> Expect.equal [ { beat = 7, column = 0 } ]
        , Test.test "点 (0,192) と (1080,12) の日差は +20.0" <|
            \_ ->
                Geometry.rate { beat = 0, column = 192 } { beat = 1080, column = 12 }
                    |> Expect.within (Expect.Absolute 1.0e-9) 20.0
        , Test.test "点 (0,192) と (1080,372) の日差は -20.0" <|
            \_ ->
                Geometry.rate { beat = 0, column = 192 } { beat = 1080, column = 372 }
                    |> Expect.within (Expect.Absolute 1.0e-9) -20.0
        , Test.test "日差の書式は小数1桁と符号" <|
            \_ ->
                Expect.equal [ "+20.0 秒/日", "-12.0 秒/日", "0.0 秒/日", "—" ]
                    [ Geometry.formatRate { beat = 0, column = 192 } { beat = 1080, column = 12 }
                    , Geometry.formatRate { beat = 0, column = 100 } { beat = 1000, column = 200 }
                    , Geometry.formatRate { beat = 0, column = 100 } { beat = 1000, column = 100 }
                    , Geometry.formatRate { beat = 0, column = 100 } { beat = 7, column = 200 }
                    ]
        , Test.test "縦表示は横表示を時計回りに90度回した座標になる" <|
            \_ ->
                Expect.equal
                    ( ( ( 416, 48 ), ( 32, 48 ) ), ( { beat = 0, column = 0 }, { beat = 0, column = 384 } ) )
                    ( ( Geometry.toScreen Vertical 1.0 { beat = 0, column = 0 }
                      , Geometry.toScreen Vertical 1.0 { beat = 0, column = 384 }
                      )
                    , ( Geometry.fromScreen Vertical 1.0 3000 416 48
                      , Geometry.fromScreen Vertical 1.0 3000 32 48
                      )
                    )
        , Test.test "両表示・全倍率で座標変換と逆変換が元に戻り日差が変わらない" <|
            \_ ->
                let
                    points =
                        [ { beat = 0, column = 0 }
                        , { beat = 123, column = 45.5 }
                        , { beat = 1080, column = 12 }
                        , { beat = 3000, column = 384 }
                        ]

                    check o s =
                        let
                            roundTrip p =
                                let
                                    ( x, y ) =
                                        Geometry.toScreen o s p
                                in
                                Geometry.fromScreen o s 3000 x y
                        in
                        List.map roundTrip points
                            |> List.map2
                                (\a b ->
                                    abs (a.beat - b.beat) < 1.0e-6 && abs (a.column - b.column) < 1.0e-6
                                )
                                points
                            |> List.all identity

                    rateUnchanged o s =
                        let
                            a =
                                { beat = 0, column = 192 }

                            b =
                                { beat = 1080, column = 12 }
                        in
                        let
                            ( ax, ay ) =
                                Geometry.toScreen o s a

                            ( bx, by ) =
                                Geometry.toScreen o s b
                        in
                        abs (Geometry.rate a b - Geometry.rate (Geometry.fromScreen o s 3000 ax ay) (Geometry.fromScreen o s 3000 bx by)) < 1.0e-6
                in
                Expect.equal True
                    (List.all
                        (\o ->
                            List.all
                                (\s -> check o s && rateUnchanged o s)
                                [ 1.0, 0.7, 0.5 ]
                        )
                        [ Horizontal, Vertical ]
                    )
        , Test.test "側面の目盛り位置" <|
            \_ ->
                Expect.equal
                    ( [ ( 60, 360 ), ( 20, 1080 ), ( 8, 2700 ) ]
                    , 21
                    )
                    ( List.filter
                        (\( v, _ ) -> v == 60 || v == 20 || v == 8)
                        (Geometry.sideTicks 3000)
                    , List.length (Geometry.sideTicks 3000)
                    )
        , Test.test "終端の目盛り位置と符号" <|
            \_ ->
                Expect.equal
                    [ ( 0, 192 ), ( 1, 167 ), ( -1, 217 ), ( 7, 17 ), ( -7, 367 ) ]
                    (List.filter (\( v, _ ) -> v == 0 || v == 1 || v == -1 || v == 7 || v == -7) (Geometry.endTicks 3000))
        , Test.test "L=2625の側面目盛りは±8がなく±9がある" <|
            \_ ->
                let
                    ticks =
                        Geometry.sideTicks 2625
                in
                Expect.equal ( False, True, 20 )
                    ( List.any (\( v, _ ) -> v == 8) ticks
                    , List.any (\( v, beat ) -> v == 9 && beat == 2400) ticks
                    , List.length ticks
                    )
        , Test.test "L=2625の終端目盛りは 192 ∓ 21.875 × 値" <|
            \_ ->
                let
                    expected =
                        List.concatMap
                            (\v ->
                                if v == 0 then
                                    [ ( 0, 192 ) ]

                                else
                                    [ ( v, 192 - 21.875 * toFloat v )
                                    , ( -v, 192 + 21.875 * toFloat v )
                                    ]
                            )
                            (List.range 0 7)
                in
                Expect.equal expected (Geometry.endTicks 2625)
        , Test.test "L=2625で横の幅と縦の高さが375小さくなる" <|
            \_ ->
                Expect.equal ( ( 3084 - 375, 3076 - 375 ), ( 448, 496 ) )
                    ( ( Geometry.graphWidth Horizontal 1.0 2625
                      , Geometry.graphHeight Vertical 1.0 2625
                      )
                    , ( Geometry.graphWidth Vertical 1.0 2625
                      , Geometry.graphHeight Horizontal 1.0 2625
                      )
                    )
        , Test.test "L=2625で fromScreen と clampPoint の拍は2625で止まる" <|
            \_ ->
                Expect.equal
                    ( ( { beat = 2625, column = 384 }, { beat = 0, column = 0 } )
                    , { beat = 2625, column = 0 }
                    , 2625
                    )
                    ( ( Geometry.clampPoint 2625 { beat = 3000, column = 500 }
                      , Geometry.clampPoint 2625 { beat = -10, column = -10 }
                      )
                    , Geometry.fromScreen Horizontal 1.0 2625 (56 + 3000) (48 + 32)
                    , (Geometry.fromScreen Vertical 1.0 2625 32 (48 + 3000)).beat
                    )
        , Test.test "縮小時は短軸方向の幅を最小幅まで広げ、1倍では変えない" <|
            \_ ->
                let
                    base =
                        "M0 0h1v1h-1zM2 3h2v1h-2z"
                in
                Expect.equal
                    ( "M0 0h2v1h-2zM2 3h2v1h-2z", base )
                    ( Geometry.widenRowPath 2.0 1.0 base
                    , Geometry.widenRowPath 1.0 1.0 base
                    )
        , Test.test "rowPath は黒点を含み、短軸方向の連続点をまとめる" <|
            \_ ->
                Expect.equal
                    ( True, True )
                    ( Geometry.rowPath 0 (List.repeat 190 0 ++ [ 128 ] ++ List.repeat 193 0) /= ""
                    , Geometry.rowPath 0 (bytesWith 0 0x80) == "M0 0h1v1h-1z"
                    )
        ]
