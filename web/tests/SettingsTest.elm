module SettingsTest exposing (suite)

import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Settings
import Test exposing (Test)
import Types exposing (ConnectionSource(..), Orientation(..), PrintPosition(..))


suite : Test
suite =
    Test.describe "Settings"
        [ Test.test "既定値は設計書どおり" <|
            \_ ->
                Expect.equal
                    { version = 1
                    , orientation = Horizontal
                    , scale = 1.0
                    , autoScroll = True
                    , showTicks = True
                    , showRateLines = True
                    , notifyFinish = True
                    , printPosition = Center
                    , autoConnect = True
                    , connectionSource = Nothing
                    , serverAddress = ""
                    }
                    Settings.default
        , Test.test "デフォルトは有効な倍率" <|
            \_ -> Expect.equal True (Settings.validScale Settings.default.scale)
        , Test.test "encode → decode の往復" <|
            \_ ->
                Decode.decodeValue Settings.decode (Settings.encode Settings.default)
                    |> Expect.equal (Ok Settings.default)
        , Test.test "項目が欠けていればその項目だけ既定値になる" <|
            \_ ->
                let
                    d =
                        Settings.default
                in
                Decode.decodeValue
                    Settings.decode
                    (Encode.object
                        [ ( "orientation", Encode.string "vertical" )
                        , ( "scale", Encode.float 0.5 )
                        ]
                    )
                    |> Expect.equal (Ok { d | orientation = Vertical, scale = 0.5 })
        , Test.test "空オブジェクトは既定値になる" <|
            \_ ->
                Decode.decodeValue Settings.decode (Encode.object [])
                    |> Expect.equal (Ok Settings.default)
        , Test.test "不正な項目はその項目だけ既定値になる" <|
            \_ ->
                let
                    d =
                        Settings.default
                in
                Decode.decodeValue
                    Settings.decode
                    (Encode.object
                        [ ( "version", Encode.string "1" )
                        , ( "orientation", Encode.string "diagonal" )
                        , ( "scale", Encode.float 0.9 )
                        , ( "autoScroll", Encode.int 1 )
                        , ( "showTicks", Encode.string "yes" )
                        , ( "showRateLines", Encode.bool True )
                        , ( "notifyFinish", Encode.bool True )
                        , ( "printPosition", Encode.string "top" )
                        , ( "autoConnect", Encode.bool False )
                        ]
                    )
                    |> Expect.equal (Ok { d | autoConnect = False })
        , Test.test "印刷位置を往復できる" <|
            \_ ->
                let
                    d =
                        Settings.default

                    encodePos p =
                        Settings.encode { d | printPosition = p }
                in
                List.map
                    (\p ->
                        Decode.decodeValue Settings.decode (encodePos p)
                            |> Result.map .printPosition
                            |> (==) (Ok p)
                    )
                    [ LeftOrTop, Center, RightOrBottom ]
                    |> Expect.equal [ True, True, True ]
        , Test.test "接続先とアドレスを往復できる" <|
            \_ ->
                let
                    d =
                        Settings.default

                    check s =
                        Decode.decodeValue Settings.decode (Settings.encode s)
                            |> Expect.equal (Ok s)
                in
                Expect.all
                    [ \_ -> check d
                    , \_ -> check { d | connectionSource = Just Usb, serverAddress = "192.168.1.20:8080" }
                    , \_ -> check { d | connectionSource = Just Server, serverAddress = "timegrapher.local" }
                    , \_ -> check { d | connectionSource = Nothing, serverAddress = "" }
                    ]
                    ()
        , Test.test "不正な接続先とアドレスは既定値になり、ほかの値を保つ" <|
            \_ ->
                let
                    d =
                        Settings.default
                in
                Decode.decodeValue
                    Settings.decode
                    (Encode.object
                        [ ( "connectionSource", Encode.string "x" )
                        , ( "serverAddress", Encode.int 5 )
                        , ( "autoScroll", Encode.bool False )
                        ]
                    )
                    |> Expect.equal (Ok { d | autoScroll = False })
        , Test.test "接続先の null は未選択として読む" <|
            \_ ->
                let
                    d =
                        Settings.default
                in
                Decode.decodeValue
                    Settings.decode
                    (Encode.object
                        [ ( "connectionSource", Encode.null )
                        , ( "autoScroll", Encode.bool False )
                        ]
                    )
                    |> Expect.equal (Ok { d | autoScroll = False })
        ]
