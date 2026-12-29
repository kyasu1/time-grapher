module ReplayTest exposing (suite)

import Expect
import Replay
import Test exposing (Test)


startBytes : List Int
startBytes =
    [ 0x1B, 0x40, 0x12, 0x41, 0x00, 0x1B, 0x40 ]


trailer : List Int
trailer =
    [ 0x1D, 0x2F, 0x00 ]


image : List Int -> List Int
image prefix =
    prefix ++ List.repeat (384 - List.length prefix) 0


row : List Int -> List Int
row payload =
    [ 0x1D, 0x2A, 0x30, 0x01 ] ++ image payload ++ trailer


endBytes : List Int -> List Int
endBytes text =
    [ 0x1D, 0x2F, 0x00, 0x1B, 0x40 ] ++ text ++ [ 0x00, 0x0A ]


measurement : List Int -> List Int
measurement text =
    startBytes ++ row [] ++ row [] ++ endBytes text


m1 : List Int
m1 =
    measurement [ 0x20, 0x41 ]


m2 : List Int
m2 =
    measurement [ 0x20, 0x42 ]


m3 : List Int
m3 =
    measurement [ 0x20, 0x43 ]


open : List Int
open =
    startBytes ++ row [] ++ row []


damagedMeasurement : List Int
damagedMeasurement =
    startBytes
        ++ row []
        ++ [ 0x00, 0x40, 0x00, 0x2A, 0x30, 0x01 ]
        ++ image [ 0x0A, 0x12, 0x1B, 0x1D, 0x0A ]
        ++ trailer
        ++ endBytes [ 0x20, 0x42 ]


suite : Test
suite =
    Test.describe "Replay"
        [ Test.test "空と行のない開始部は測定にならない" <|
            \_ ->
                Expect.equal [ [], [] ]
                    [ Replay.split []
                    , Replay.split [ 0x1B, 0x40, 0x12, 0x41, 0x00 ]
                    ]
        , Test.test "1回分の測定はそのまま1つになる" <|
            \_ ->
                Replay.split m1
                    |> Expect.equal [ m1 ]
        , Test.test "3回分の測定を古い順に3つへ分ける" <|
            \_ ->
                Replay.split (m1 ++ m2 ++ m3)
                    |> Expect.equal [ m1, m2, m3 ]
        , Test.test "終了部のない最後の測定も1つとして残す" <|
            \_ ->
                Replay.split (m1 ++ open)
                    |> Expect.equal [ m1, open ]
        , Test.test "終了部の後に続く行のないバイトは測定に数えない" <|
            \_ ->
                Replay.split (m1 ++ [ 0x1B, 0x40, 0x12, 0x41, 0x00 ])
                    |> Expect.equal [ m1 ]
        , Test.test "測定の前の行のない部分は次の測定の先頭に含める" <|
            \_ ->
                Replay.split ([ 0x00, 0x0A ] ++ m1)
                    |> Expect.equal [ [ 0x00, 0x0A ] ++ m1 ]
        , Test.test "2行目の先頭が化け、画像に0Aを含む測定は1つのまま" <|
            \_ ->
                Replay.split damagedMeasurement
                    |> Expect.equal [ damagedMeasurement ]
        ]
