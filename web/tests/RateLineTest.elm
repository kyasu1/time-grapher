module RateLineTest exposing (suite)

import Expect
import Geometry
import RateLine
import Test exposing (Test)
import Types exposing (Orientation(..), Point, RateLine)


pt : Float -> Float -> Point
pt beat column =
    { beat = beat, column = column }


suite : Test
suite =
    Test.describe "RateLine"
        [ Test.test "5px以上のドラッグで線を作れる" <|
            \_ ->
                RateLine.create 1 Vertical 1.0 3000 (pt 0 100) (pt 5 100)
                    |> Expect.equal (Just { id = 1, start = pt 0 100, end = pt 5 100 })
        , Test.test "5px未満のドラッグでは線を作らない" <|
            \_ ->
                Expect.equal ( Nothing, Nothing )
                    ( RateLine.create 1 Vertical 1.0 3000 (pt 0 100) (pt 0 104)
                    , RateLine.create 2 Vertical 0.5 3000 (pt 0 100) (pt 0 108)
                    )
        , Test.test "範囲外の座標は 0..3000 / 0..384 に収める" <|
            \_ ->
                RateLine.create 1 Horizontal 1.0 3000 (pt -10 500) (pt 3010 -10)
                    |> Expect.equal (Just { id = 1, start = pt 0 384, end = pt 3000 0 })
        , Test.test "12px以内のハンドルを選ぶ" <|
            \_ ->
                let
                    line =
                        { id = 7, start = pt 100 100, end = pt 200 200 }
                in
                Expect.equal
                    ( Just { id = 7, isStart = True, offsetBeat = 0, offsetColumn = 0 }
                    , Just { id = 7, isStart = False, offsetBeat = 0, offsetColumn = 0 }
                    , Nothing
                    )
                    ( RateLine.nearestHandle Vertical 1.0 3000 (Geometry.toScreen Vertical 1.0 line.start |> Tuple.first) (Geometry.toScreen Vertical 1.0 line.start |> Tuple.second) [ line ]
                    , RateLine.nearestHandle Vertical 1.0 3000 (Geometry.toScreen Vertical 1.0 line.end |> Tuple.first) (Geometry.toScreen Vertical 1.0 line.end |> Tuple.second) [ line ]
                    , RateLine.nearestHandle Vertical 1.0 3000 ((Geometry.toScreen Vertical 1.0 line.end |> Tuple.first) + 20) (Geometry.toScreen Vertical 1.0 line.end |> Tuple.second) [ line ]
                    )
        , Test.test "ハンドルを動かすと座標がクランプされる" <|
            \_ ->
                let
                    line =
                        { id = 7, start = pt 100 100, end = pt 200 200 }

                    moved =
                        RateLine.updateHandle 3000 7 True (pt -50 500) [ line ]
                in
                Expect.equal [ { line | start = pt 0 384 } ] moved
        , Test.test "矢印キーで縦横とも1ドット、Shiftで10ドット動き、縦の右はcolumnが減る" <|
            \_ ->
                Expect.equal
                    [ pt 1 100
                    , pt 10 100
                    , pt 0 99
                    , pt 0 90
                    , pt 1 100
                    , pt 10 100
                    ]
                    [ RateLine.moveByKey Vertical 3000 "ArrowDown" False (pt 0 100)
                    , RateLine.moveByKey Vertical 3000 "ArrowDown" True (pt 0 100)
                    , RateLine.moveByKey Vertical 3000 "ArrowRight" False (pt 0 100)
                    , RateLine.moveByKey Vertical 3000 "ArrowRight" True (pt 0 100)
                    , RateLine.moveByKey Horizontal 3000 "ArrowRight" False (pt 0 100)
                    , RateLine.moveByKey Horizontal 3000 "ArrowRight" True (pt 0 100)
                    ]
        , Test.test "L=2625では作成・ドラッグ・キー操作の端が2625で止まる" <|
            \_ ->
                let
                    created =
                        RateLine.create 1 Horizontal 1.0 2625 (pt -10 100) (pt 3010 100)

                    moved =
                        RateLine.updateHandle 2625 1 True (pt 4000 500) [ { id = 1, start = pt 100 100, end = pt 200 200 } ]

                    keyed =
                        [ RateLine.moveByKey Horizontal 2625 "ArrowRight" True (pt 2620 100)
                        , RateLine.moveByKey Vertical 2625 "ArrowDown" True (pt 2620 100)
                        ]
                in
                Expect.equal
                    ( Just { id = 1, start = pt 0 100, end = pt 2625 100 }
                    , [ { id = 1, start = pt 2625 384, end = pt 200 200 } ]
                    , [ pt 2625 100, pt 2625 100 ]
                    )
                    ( created, moved, keyed )
        , Test.test "縦表示で引いた線の日差は同じ2点の横表示と一致する" <|
            \_ ->
                let
                    verticalLine =
                        RateLine.create 1 Vertical 1.0 3000
                            (Geometry.fromScreen Vertical 1.0 3000 224 48)
                            (Geometry.fromScreen Vertical 1.0 3000 404 1128)

                    horizontalLine =
                        RateLine.create 2 Horizontal 1.0 3000
                            (Geometry.fromScreen Horizontal 1.0 3000 56 272)
                            (Geometry.fromScreen Horizontal 1.0 3000 1136 92)
                in
                Expect.equal
                    ( Just "+20.0 秒/日", Just "+20.0 秒/日" )
                    ( Maybe.map RateLine.label verticalLine
                    , Maybe.map RateLine.label horizontalLine
                    )
        , Test.test "測定線のラベルは小数1桁で、beat差8未満は —" <|
            \_ ->
                Expect.equal ( "+20.0 秒/日", "—" )
                    ( RateLine.label { id = 1, start = pt 0 192, end = pt 1080 12 }
                    , RateLine.label { id = 2, start = pt 0 192, end = pt 7 12 }
                    )
        ]
