module ConnectionChoiceTest exposing (suite)

import ConnectionChoice exposing (Environment, Startup(..))
import Expect
import Settings
import Test exposing (Test)
import Types exposing (ConnectionSource(..), Settings)


env : Bool -> Bool -> Maybe String -> Environment
env serialSupported serverSupported servedFrom =
    { serialSupported = serialSupported
    , serverSupported = serverSupported
    , servedFrom = servedFrom
    }


settingsWith : Maybe ConnectionSource -> Settings
settingsWith source =
    let
        d =
            Settings.default
    in
    { d | connectionSource = source }


settingsWithAddress : Maybe ConnectionSource -> String -> Settings
settingsWithAddress source address =
    let
        d =
            Settings.default
    in
    { d | connectionSource = source, serverAddress = address }


settingsNoAuto : Maybe ConnectionSource -> String -> Settings
settingsNoAuto source address =
    let
        d =
            Settings.default
    in
    { d | autoConnect = False, connectionSource = source, serverAddress = address }


suite : Test
suite =
    Test.describe "ConnectionChoice"
        [ Test.describe "usable" <|
            let
                cases =
                    [ { name = "USB対応ならUSBは使える", env = env True False Nothing, source = Usb, expected = True }
                    , { name = "USB非対応ならUSBは使えない", env = env False True Nothing, source = Usb, expected = False }
                    , { name = "サーバー対応ならサーバーは使える", env = env True True Nothing, source = Server, expected = True }
                    , { name = "サーバー非対応ならサーバーは使えない", env = env True False Nothing, source = Server, expected = False }
                    ]
            in
            List.map
                (\c ->
                    Test.test c.name <|
                        \_ -> Expect.equal c.expected (ConnectionChoice.usable c.env c.source)
                )
                cases
        , Test.describe "effectiveSource" <|
            let
                cases =
                    [ { name = "USBもサーバーも使え、記憶なしなら未選択", env = env True True Nothing, remembered = Nothing, expected = Nothing }
                    , { name = "USBもサーバーも使え、サーバーを記憶していればサーバー", env = env True True Nothing, remembered = Just Server, expected = Just Server }
                    , { name = "USBもサーバーも使え、USBを記憶していればUSB", env = env True True Nothing, remembered = Just Usb, expected = Just Usb }
                    , { name = "USBだけ使え、記憶なしならUSB", env = env True False Nothing, remembered = Nothing, expected = Just Usb }
                    , { name = "USBだけ使え、サーバーを記憶していてもUSB", env = env True False Nothing, remembered = Just Server, expected = Just Usb }
                    , { name = "サーバーだけ使え、Piから開いたら記憶なしでもサーバー", env = env False True (Just "timegrapher.local"), remembered = Nothing, expected = Just Server }
                    , { name = "サーバーだけ使え、Piから開いたらUSBの記憶は無視してサーバー", env = env False True (Just "timegrapher.local"), remembered = Just Usb, expected = Just Server }
                    , { name = "サーバーだけ使え、Piから開いていなければ記憶なしは未選択", env = env False True Nothing, remembered = Nothing, expected = Nothing }
                    , { name = "サーバーだけ使え、Piから開いていなければUSBの記憶も未選択", env = env False True Nothing, remembered = Just Usb, expected = Nothing }
                    , { name = "サーバーだけ使え、Piから開いていなくてもサーバーの記憶ならサーバー", env = env False True Nothing, remembered = Just Server, expected = Just Server }
                    , { name = "どちらも使えなければ記憶にかかわらず未選択", env = env False False Nothing, remembered = Nothing, expected = Nothing }
                    , { name = "どちらも使えなければサーバーの記憶も未選択", env = env False False Nothing, remembered = Just Server, expected = Nothing }
                    ]
            in
            List.map
                (\c ->
                    Test.test c.name <|
                        \_ -> Expect.equal c.expected (ConnectionChoice.effectiveSource c.env (settingsWith c.remembered))
                )
                cases
        , Test.describe "effectiveAddress" <|
            let
                cases =
                    [ { name = "記憶したアドレスがあればそれを使う", env = env True True (Just "timegrapher.local"), settings = settingsWithAddress Nothing "192.168.1.20:8080", expected = "192.168.1.20:8080" }
                    , { name = "記憶がなければ servedFrom を使う", env = env False True (Just "timegrapher.local"), settings = settingsWith Nothing, expected = "timegrapher.local" }
                    , { name = "どちらもなければ空文字", env = env True True Nothing, settings = settingsWith Nothing, expected = "" }
                    ]
            in
            List.map
                (\c ->
                    Test.test c.name <|
                        \_ -> Expect.equal c.expected (ConnectionChoice.effectiveAddress c.env c.settings)
                )
                cases
        , Test.describe "parseAddress" <|
            let
                shapeError =
                    Err "アドレスの形が正しくありません。例: timegrapher.local"

                cases =
                    [ { name = "前後の空白と http:// と末尾の / を取り除く", input = " http://timegrapher.local/ ", expected = Ok "timegrapher.local" }
                    , { name = "ポート付きのIPアドレスを通す", input = "192.168.1.20:8080", expected = Ok "192.168.1.20:8080" }
                    , { name = "http:// 付きのホストとポートを通す", input = "http://192.168.1.20:8080/", expected = Ok "192.168.1.20:8080" }
                    , { name = "空は理由を返す", input = "", expected = Err "アドレスを入力してください。" }
                    , { name = "空白だけも空として扱う", input = "   ", expected = Err "アドレスを入力してください。" }
                    , { name = "https:// は理由を返す", input = "https://timegrapher.local", expected = Err "https:// では接続できません。ホスト名だけを入力してください。" }
                    , { name = "空白付きの https:// も理由を返す", input = " https://timegrapher.local/ ", expected = Err "https:// では接続できません。ホスト名だけを入力してください。" }
                    , { name = "空白を含むアドレスは不正", input = "a b", expected = shapeError }
                    , { name = "パス付きは不正", input = "host/path", expected = shapeError }
                    , { name = "ポート0は不正", input = "host:0", expected = shapeError }
                    , { name = "65536は不正", input = "host:65536", expected = shapeError }
                    , { name = "数字でないポートは不正", input = "host:x", expected = shapeError }
                    , { name = "user@host は不正", input = "user@host", expected = shapeError }
                    ]
            in
            List.map
                (\c ->
                    Test.test c.name <|
                        \_ -> Expect.equal c.expected (ConnectionChoice.parseAddress c.input)
                )
                cases
        , Test.describe "startup" <|
            let
                cases =
                    [ { name = "autoConnect が無効なら常に待つ（USBの記憶）", env = env True True Nothing, grantedPortCount = 1, settings = settingsNoAuto (Just Usb) "", expected = Wait }
                    , { name = "autoConnect が無効なら常に待つ（サーバーの記憶）", env = env True True Nothing, grantedPortCount = 1, settings = settingsNoAuto (Just Server) "timegrapher.local", expected = Wait }
                    , { name = "autoConnect が無効なら常に待つ（記憶なし）", env = env True True Nothing, grantedPortCount = 1, settings = settingsNoAuto Nothing "", expected = Wait }
                    , { name = "USBを記憶し、ポートが1つならUSBに接続して記憶は変えない", env = env True True Nothing, grantedPortCount = 1, settings = settingsWith (Just Usb), expected = ConnectUsb { remember = False } }
                    , { name = "USBを記憶し、ポートが0なら待つ", env = env True True Nothing, grantedPortCount = 0, settings = settingsWith (Just Usb), expected = Wait }
                    , { name = "USBを記憶し、ポートが2なら待つ", env = env True True Nothing, grantedPortCount = 2, settings = settingsWith (Just Usb), expected = Wait }
                    , { name = "サーバーを記憶し、記憶したアドレスへ接続する", env = env True True Nothing, grantedPortCount = 1, settings = settingsWithAddress (Just Server) "192.168.1.20:8080", expected = ConnectServer "192.168.1.20:8080" }
                    , { name = "サーバーを記憶し、アドレスが空なら servedFrom へ接続する", env = env False True (Just "timegrapher.local"), grantedPortCount = 0, settings = settingsWith (Just Server), expected = ConnectServer "timegrapher.local" }
                    , { name = "記憶なしでポートが1つならUSBに接続して記憶する", env = env True True Nothing, grantedPortCount = 1, settings = settingsWith Nothing, expected = ConnectUsb { remember = True } }
                    , { name = "記憶なしでポートが0なら待つ", env = env True True Nothing, grantedPortCount = 0, settings = settingsWith Nothing, expected = Wait }
                    , { name = "記憶なしでポートが2なら待つ", env = env True True Nothing, grantedPortCount = 2, settings = settingsWith Nothing, expected = Wait }
                    , { name = "USB非対応ならポートが1つでもUSBには接続しない", env = env False True Nothing, grantedPortCount = 1, settings = settingsWith Nothing, expected = Wait }
                    , { name = "使えないサーバーの記憶は未選択として扱い、USBに接続しても記憶は消さない", env = env True False Nothing, grantedPortCount = 1, settings = settingsWithAddress (Just Server) "timegrapher.local", expected = ConnectUsb { remember = False } }
                    , { name = "使えないUSBの記憶は未選択として扱い、USB非対応なら待つ", env = env False True Nothing, grantedPortCount = 0, settings = settingsWith (Just Usb), expected = Wait }
                    ]
            in
            List.map
                (\c ->
                    Test.test c.name <|
                        \_ -> Expect.equal c.expected (ConnectionChoice.startup c.env c.grantedPortCount c.settings)
                )
                cases
        ]
