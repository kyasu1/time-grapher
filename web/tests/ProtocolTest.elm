module ProtocolTest exposing (suite)

import Expect
import Geometry
import Measurement
import Protocol
import Test exposing (Test)
import Types exposing (Event(..), Phase(..))


feedAll : List Int -> List Event
feedAll bytes =
    List.foldl
        (\byte (parser, events) ->
            let
                (next, evs) =
                    Protocol.feed parser byte
            in
            ( next, evs ++ events )
        )
        ( Protocol.initial, [] )
        bytes
        |> Tuple.second
        |> List.reverse


rowBytes : List Int
rowBytes =
    [ 29, 42, 48, 1 ] ++ List.repeat 384 0 ++ [ 29, 47, 1 ]

suite : Test
suite =
    Test.describe "Protocol"
        [ Test.test "行を1つ発行する" <|
            \_ ->
                feedAll rowBytes
                    |> Expect.equal [ RowReceived (List.repeat 384 0) ]
        , Test.test "受信区切りで結果が変わらない" <|
            \_ ->
                let
                    all =
                        feedAll (rowBytes ++ rowBytes)
                in
                Expect.equal 2
                    (List.length
                        (List.filter
                            (\e ->
                                case e of
                                    RowReceived _ ->
                                        True

                                    _ ->
                                        False
                            )
                            all
                        )
                    )
        , Test.test "終了部のテキスト" <|
            \_ ->
                feedAll (rowBytes ++ [ 29, 47, 1, 2, 3, 65, 10 ])
                    |> Expect.equal
                        [ RowReceived (List.repeat 384 0), TextLine [ 65 ] ]
        , Test.test "測定は行で始まりTextLineで終わる" <|
            \_ ->
                feedAll (rowBytes ++ [ 29, 47, 1, 2, 3, 65, 10 ])
                    |> List.foldl Measurement.applyEvent Measurement.initial
                    |> .phase
                    |> Expect.equal Finished
        , Test.test "rowPath は黒点を含む" <|
            \_ ->
                Geometry.rowPath 0 (List.repeat 190 0 ++ [ 128 ] ++ List.repeat 193 0)
                    |> Expect.notEqual ""
        ]
