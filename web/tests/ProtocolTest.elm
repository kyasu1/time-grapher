module ProtocolTest exposing (suite)

import Expect
import Protocol exposing (Parser)
import Test exposing (Test)
import Types exposing (Event(..))


rowHeader : List Int
rowHeader =
    [ 0x1D, 0x2A, 0x30, 0x01 ]


trailer : List Int
trailer =
    [ 0x1D, 0x2F, 0x00 ]


image : List Int -> List Int
image prefix =
    prefix ++ List.repeat (384 - List.length prefix) 0


rowBytes : List Int
rowBytes =
    rowHeader ++ image [] ++ trailer


endBytes : List Int -> List Int
endBytes textBytes =
    [ 0x1D, 0x2F, 0x00, 0x1B, 0x40 ] ++ textBytes ++ [ 0x00, 0x0A ]


feedBytes : Parser -> List Int -> ( Parser, List Event )
feedBytes parser bytes =
    List.foldl
        (\byte ( p, acc ) ->
            let
                ( next, evs ) =
                    Protocol.feed p byte
            in
            ( next, acc ++ evs )
        )
        ( parser, [] )
        bytes


feedAll : List Int -> List Event
feedAll bytes =
    Tuple.second (feedBytes Protocol.initial bytes)


feedChunks : Int -> List Int -> List Event
feedChunks size bytes =
    splitChunks size bytes
        |> List.foldl
            (\part ( p, acc ) ->
                let
                    ( next, evs ) =
                        feedBytes p part
                in
                ( next, acc ++ evs )
            )
            ( Protocol.initial, [] )
        |> Tuple.second


splitChunks : Int -> List Int -> List (List Int)
splitChunks size bytes =
    if List.isEmpty bytes then
        []

    else
        List.take size bytes :: splitChunks size (List.drop size bytes)

suite : Test
suite =
    Test.describe "Protocol"
        [ Test.test "行を1つ発行する" <|
            \_ ->
                feedAll rowBytes
                    |> Expect.equal [ RowReceived (image []) ]
        , Test.test "受信区切り（1,7,64,255,1000バイトと一括）で結果が変わらない" <|
            \_ ->
                let
                    telegram =
                        rowBytes ++ rowBytes ++ endBytes [ 0x20, 0x41, 0x42 ]
                in
                Expect.equal
                    [ feedAll telegram
                    , feedChunks 1 telegram
                    , feedChunks 7 telegram
                    , feedChunks 64 telegram
                    , feedChunks 255 telegram
                    , feedChunks 1000 telegram
                    ]
                    (List.repeat 6 [ RowReceived (image []), RowReceived (image []), TextLine [ 0x20, 0x41, 0x42, 0x00 ] ])
        , Test.test "画像データ内の 0A 12 1B 1D を命令と解釈しない" <|
            \_ ->
                let
                    payload =
                        image [ 0x0A, 0x12, 0x1B, 0x1D, 0x0A, 0x1D, 0x2F, 0x00 ]
                in
                feedAll (rowHeader ++ payload ++ trailer)
                    |> Expect.equal [ RowReceived payload ]
        , Test.test "行の前の 1B 40 と 12 23 05 を読み飛ばす" <|
            \_ ->
                feedAll ([ 0x1B, 0x40, 0x12, 0x23, 0x05 ] ++ rowBytes)
                    |> Expect.equal [ RowReceived (image []) ]
        , Test.test "Seek で行の途中から始めても次の 1D 2A から復帰する" <|
            \_ ->
                feedAll (List.repeat 20 0xFF ++ [ 0x1B, 0x40 ] ++ rowBytes)
                    |> Expect.equal [ RowReceived (image []) ]
        , Test.test "Seek は 1D 2F と文字を解釈しない" <|
            \_ ->
                feedAll (endBytes [ 0x41, 0x42 ] ++ rowBytes)
                    |> Expect.equal [ RowReceived (image []) ]
        , Test.test "2回分の電文で1回目の文字列が2回目に混ざらない" <|
            \_ ->
                feedAll
                    (rowBytes
                        ++ endBytes [ 0x41, 0x42 ]
                        ++ rowBytes
                        ++ endBytes [ 0x43 ]
                    )
                    |> List.filter
                        (\e ->
                            case e of
                                TextLine _ ->
                                    True

                                _ ->
                                    False
                        )
                    |> Expect.equal [ TextLine [ 0x41, 0x42, 0x00 ], TextLine [ 0x43, 0x00 ] ]
        , Test.test "行ヘッダが 30 01 以外なら警告する" <|
            \_ ->
                feedAll ([ 0x1D, 0x2A, 0x31, 0x01 ] ++ image [] ++ trailer)
                    |> Expect.equal
                        [ ProtocolWarning { code = "row-header", count = 1 }
                        , RowReceived (image [])
                        ]
        , Test.test "行トレーラが 1D 2F で始まらなければ警告する" <|
            \_ ->
                let
                    bad =
                        rowHeader ++ image [] ++ [ 0x00, 0x00, 0x00 ]
                in
                feedAll bad
                    |> Expect.equal
                        [ RowReceived (image [])
                        , ProtocolWarning { code = "row-trailer", count = 1 }
                        ]
        , Test.test "文字バッファは256バイトまでで超過を警告する" <|
            \_ ->
                let
                    events =
                        feedAll (rowHeader ++ image [] ++ trailer ++ endBytes (List.repeat 300 0x41))
                in
                Expect.equal
                    (List.length (List.filter isTextLine events) == 1
                        && List.length (List.filter isWarning events) == 1
                    )
                    True
        ]


isTextLine : Event -> Bool
isTextLine e =
    case e of
        TextLine _ ->
            True

        _ ->
            False


isWarning : Event -> Bool
isWarning e =
    case e of
        ProtocolWarning _ ->
            True

        _ ->
            False
