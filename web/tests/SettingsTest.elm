module SettingsTest exposing (suite)

import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Settings
import Test exposing (Test)

suite : Test
suite =
    Test.describe "Settings"
        [ Test.test "デフォルトは有効な倍率" <|
            \_ -> Expect.equal True (Settings.validScale Settings.default.scale)
        , Test.test "encode → decode の往復" <|
            \_ ->
                Decode.decodeValue Settings.decode (Settings.encode Settings.default)
                    |> Expect.equal (Ok Settings.default)
        , Test.test "不正な倍率は既定に戻る" <|
            \_ ->
                Decode.decodeValue
                    Settings.decode
                    (Encode.object
                        [ ( "version", Encode.int 1 )
                        , ( "orientation", Encode.string "horizontal" )
                        , ( "scale", Encode.float 0.9 )
                        , ( "showTicks", Encode.bool True )
                        , ( "autoScroll", Encode.bool True )
                        , ( "showRateLines", Encode.bool True )
                        , ( "notifyFinish", Encode.bool True )
                        , ( "autoConnect", Encode.bool True )
                        , ( "printPosition", Encode.string "center" )
                        ]
                    )
                    |> Expect.equal (Ok Settings.default)
        ]
