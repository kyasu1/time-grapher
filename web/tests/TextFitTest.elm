module TextFitTest exposing (suite)

import Expect
import Test exposing (Test)
import TextFit


suite : Test
suite =
    Test.describe "TextFit"
        [ Test.test "文字幅は日本語を1文字分、記号と空白を狭く見積もる" <|
            \_ ->
                Expect.equal
                    [ 13, 10.4, 4.42, 8.71 ]
                    [ TextFit.estimateTextWidth 13 "あ"
                    , TextFit.estimateTextWidth 13 "A"
                    , TextFit.estimateTextWidth 13 " "
                    , TextFit.estimateTextWidth 13 "+"
                    ]
        , Test.test "幅に収まるときは元の文字の大きさのまま" <|
            \_ ->
                Expect.equal 13
                    (TextFit.fitFontSize 13 400 "No.00  F=8.0 → 7振動で再計算")
        , Test.test "幅に収まらないときは全文が収まる大きさまで小さくする" <|
            \_ ->
                let
                    text =
                        "No.00/00_05:17:37_+19C6  F=8.0 → 7振動で再計算"

                    fitted =
                        TextFit.fitFontSize 13 232 text

                    expected =
                        13 * 232 / TextFit.estimateTextWidth 13 text
                in
                Expect.all
                    [ \_ -> Expect.within (Expect.Absolute 1.0e-9) expected fitted
                    , \_ -> Expect.lessThan 13 fitted
                    , \_ ->
                        Expect.atMost (232 + 1.0e-9)
                            (TextFit.estimateTextWidth fitted text)
                    ]
                    ()
        ]
