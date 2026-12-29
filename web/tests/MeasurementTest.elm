module MeasurementTest exposing (suite)

import Array
import Expect
import Measurement
import Test exposing (Test)
import Time
import Types exposing (EndReason(..), Event(..), Measurement, Phase(..))


rowImage : List Int
rowImage =
    List.repeat 185 0 ++ [ 0x80 ] ++ List.repeat 198 0


rowEvent : Event
rowEvent =
    RowReceived rowImage


feedRows : Int -> Measurement -> Measurement
feedRows n m =
    feedN n m


feedN : Int -> Measurement -> Measurement
feedN n m =
    if n <= 0 then
        m

    else
        feedN (n - 1) (Measurement.applyEvent rowEvent m)


started : Int -> Measurement
started rows =
    Measurement.arm Measurement.initial
        |> Measurement.applyEvent rowEvent
        |> feedRows (rows - 1)


endReason : Measurement -> Maybe EndReason
endReason m =
    case m.phase of
        Ended r ->
            Just r

        _ ->
            Nothing


suite : Test
suite =
    Test.describe "Measurement"
        [ Test.test "最初の行が行0として残る" <|
            \_ ->
                let
                    m =
                        Measurement.arm Measurement.initial
                            |> Measurement.applyEvent rowEvent
                in
                Expect.equal ( Measuring, 1, Just 0 )
                    ( m.phase, List.length (Array.toList m.rows), List.head (Array.toList m.rows) |> Maybe.map .index )
        , Test.test "376行目を描かず、警告は1回だけ" <|
            \_ ->
                let
                    m375 =
                        started 375

                    m376 =
                        Measurement.applyEvent rowEvent m375

                    m377 =
                        Measurement.applyEvent rowEvent m376

                    warnings =
                        List.filter (\w -> w.code == "too-many-rows") m377.warnings
                in
                Expect.equal ( 375, 1, 1 )
                    ( List.length (Array.toList m377.rows)
                    , List.length warnings
                    , List.head warnings |> Maybe.map .count |> Maybe.withDefault 0
                    )
        , Test.test "切断で Ended ConnectionLost になり行が残る" <|
            \_ ->
                let
                    m =
                        started 10 |> Measurement.finish ConnectionLost
                in
                Expect.equal ( Just ConnectionLost, 10 )
                    ( endReason m, List.length (Array.toList m.rows) )
        , Test.test "終了部を行数375で受けると Completed、100で受けると StoppedEarly" <|
            \_ ->
                Expect.equal ( Just Completed, Just StoppedEarly )
                    ( endReason (Measurement.applyEvent (TextLine []) (started 375))
                    , endReason (Measurement.applyEvent (TextLine []) (started 100))
                    )
        , Test.test "Idle と Ended で届いた行は表示中のグラフを変えない" <|
            \_ ->
                let
                    ended =
                        started 5 |> Measurement.applyEvent (TextLine [])

                    idleWithGraph =
                        Measurement.arm ended |> Measurement.disarm

                    afterIdle =
                        Measurement.applyEvent rowEvent idleWithGraph

                    afterEnded =
                        Measurement.applyEvent rowEvent ended
                in
                Expect.equal ( idleWithGraph, ended )
                    ( afterIdle, afterEnded )
        , Test.test "659秒では測定が続き、660秒で TimedOut、その後は無視される" <|
            \_ ->
                let
                    t0 =
                        Time.millisToPosix 0

                    t659 =
                        Time.millisToPosix (659 * 1000)

                    t660 =
                        Time.millisToPosix (660 * 1000)

                    m0 =
                        started 3

                    at659 =
                        Measurement.checkTimeout t659 (Just t0) m0

                    at660 =
                        Measurement.checkTimeout t660 (Just t0) at659

                    afterRow =
                        Measurement.applyEvent rowEvent at660

                    afterText =
                        Measurement.applyEvent (TextLine []) afterRow
                in
                Expect.equal ( Measuring, Just TimedOut, at660 )
                    ( at659.phase
                    , endReason at660
                    , afterText
                    )
        , Test.test "10秒の途切れを検知でき、測定は続く" <|
            \_ ->
                let
                    t0 =
                        Time.millisToPosix 0

                    t9 =
                        Time.millisToPosix 9000

                    t10 =
                        Time.millisToPosix 10000

                    m =
                        started 2
                in
                Expect.equal ( False, True, Measuring )
                    ( Measurement.isStale t9 (Just t0)
                    , Measurement.isStale t10 (Just t0)
                    , (Measurement.applyEvent rowEvent m).phase
                    )
        , Test.test "打点のない行と枠線だけの行は打点なしとみなす" <|
            \_ ->
                let
                    emptyRow =
                        List.repeat 384 0

                    frameOnly =
                        List.repeat 384 0
                            |> List.indexedMap
                                (\i _ ->
                                    if i == 0 || i == 383 || i == 192 then
                                        0xFF

                                    else
                                        0
                                )
                in
                Expect.equal ( False, False, True )
                    ( Measurement.rowHasBeats emptyRow
                    , Measurement.rowHasBeats frameOnly
                    , Measurement.rowHasBeats rowImage
                    )
        , Test.test "受信した測定の用紙の長さは常に3000" <|
            \_ ->
                let
                    ended =
                        started 375
                            |> Measurement.applyEvent (TextLine [])
                in
                Expect.equal ( ( 3000, 3000 ), ( 3000, 3000 ) )
                    ( ( Measurement.initial.beats, (started 1).beats )
                    , ( ended.beats, (Measurement.arm Measurement.initial).beats )
                    )
        ]

