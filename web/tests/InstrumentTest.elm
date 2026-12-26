module InstrumentTest exposing (suite)

import Expect
import Instrument
import Test exposing (Test)
import Types exposing (Point, RateLine)


line : Float -> Float -> RateLine
line endBeat endColumn =
    { id = 1
    , start = { beat = 0, column = 192 }
    , end = { beat = endBeat, column = endColumn }
    }


suite : Test
suite =
    Test.describe "Instrument"
        [ Test.test "針の角度は日差×2で、±60を超えると端で止まる" <|
            \_ ->
                Expect.equal
                    [ Just 0
                    , Just 40
                    , Just -40
                    , Just 120
                    , Just -120
                    , Just 120
                    , Just -120
                    ]
                    [ Instrument.needleAngle (Just (line 1000 192))
                    , Instrument.needleAngle (Just (line 1080 12))
                    , Instrument.needleAngle (Just (line 1080 372))
                    , Instrument.needleAngle (Just (line 108 102))
                    , Instrument.needleAngle (Just (line 108 282))
                    , Instrument.needleAngle (Just (line 360 12))
                    , Instrument.needleAngle (Just (line 360 372))
                    ]
        , Test.test "線がないときと値が—のときは針を出さない" <|
            \_ ->
                Expect.equal
                    ( ( Nothing, Nothing ), ( False, False ) )
                    ( ( Instrument.needleAngle Nothing
                      , Instrument.needleAngle (Just (line 7 202))
                      )
                    , ( Instrument.hasNeedle Nothing
                      , Instrument.hasNeedle (Just (line 7 202))
                      )
                    )
        , Test.test "数字は実際の日差を出し、範囲外でも端に丸めない" <|
            \_ ->
                Expect.equal
                    [ "線を引くと表示"
                    , "+20.0"
                    , "-20.0"
                    , "+100.0"
                    , "—"
                    ]
                    [ Instrument.valueText Nothing
                    , Instrument.valueText (Just (line 1080 12))
                    , Instrument.valueText (Just (line 1080 372))
                    , Instrument.valueText (Just (line 108 102))
                    , Instrument.valueText (Just (line 7 202))
                    ]
        , Test.test "スクリーンリーダー用の文に日差の値を含める" <|
            \_ ->
                let
                    has text value =
                        String.contains value text
                in
                Expect.equal
                    [ True, True, True, True, True ]
                    [ has (Instrument.screenReaderText Nothing) "日差"
                    , has (Instrument.screenReaderText (Just (line 1080 12))) "日差"
                    , has (Instrument.screenReaderText (Just (line 1080 12))) "+20.0 秒/日"
                    , has (Instrument.screenReaderText (Just (line 1080 372))) "-20.0 秒/日"
                    , has (Instrument.screenReaderText (Just (line 7 202))) "日差"
                    ]
        ]
