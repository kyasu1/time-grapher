module GeometryTest exposing (suite)

import Expect
import Geometry
import Test exposing (Test)
import Types exposing (Orientation(..), Point)

suite : Test
suite =
    Test.describe "Geometry"
        [ Test.test "縦向きの幅" <|
            \_ -> Expect.equal 448 (Geometry.graphWidth Vertical 1.0)
        , Test.test "横向きの高さ" <|
            \_ -> Expect.equal 496 (Geometry.graphHeight Horizontal 1.0)
        , Test.test "倍率0.5で短軸が半分" <|
            \_ -> Expect.equal 256 (Geometry.graphWidth Vertical 0.5)
        , Test.test "レート計算" <|
            \_ ->
                Geometry.rate { beat = 0, column = 100 } { beat = 1000, column = 100 }
                    |> Expect.equal 0.0
        , Test.test "レートの書式" <|
            \_ ->
                Geometry.formatRate { beat = 0, column = 100 } { beat = 1000, column = 200 }
                    |> Expect.equal "-12 秒/日"
        ]
