module MainTest exposing (suite)

import Array exposing (Array)
import Bitwise
import Bytes
import Bytes.Encode as BytesEncode
import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Main exposing (Model)
import Measurement
import Msg exposing (DragState(..), Msg(..))
import Ports exposing (FromJs(..))
import SevenBeat
import Settings
import Test exposing (Test)
import Time
import Types exposing (Connection(..), ConnectionSource(..), EndReason(..), Phase(..), Row, Settings)


rowBytes : List Int
rowBytes =
    [ 0x1D, 0x2A, 0x30, 0x01 ]
        ++ List.repeat 192 0
        ++ [ 0x80 ]
        ++ List.repeat 191 0
        ++ [ 0x1D, 0x2F, 0x00 ]


badRowBytes : List Int
badRowBytes =
    [ 0x1D, 0x2A, 0x31, 0x01 ]
        ++ List.repeat 384 0
        ++ [ 0x1D, 0x2F, 0x00 ]


endBytes : List Int
endBytes =
    [ 0x1D, 0x2F, 0x00, 0x1B, 0x40, 0x41, 0x00, 0x0A ]


flags : Ports.Flags
flags =
    { serialSupported = True
    , grantedPortCount = 0
    , settings = Nothing
    , serverSupported = False
    , servedFrom = Nothing
    , copySupported = True
    }


serverFlags : Ports.Flags
serverFlags =
    { serialSupported = False
    , grantedPortCount = 0
    , settings = Nothing
    , serverSupported = True
    , servedFrom = Just "timegrapher.local"
    , copySupported = False
    }


bothFlags : Ports.Flags
bothFlags =
    { serialSupported = True
    , grantedPortCount = 0
    , settings = Nothing
    , serverSupported = True
    , servedFrom = Nothing
    , copySupported = True
    }


settingsWith : Maybe ConnectionSource -> String -> Settings
settingsWith source address =
    let
        d =
            Settings.default
    in
    { d | connectionSource = source, serverAddress = address }


flagsWithSettings : Ports.Flags -> Maybe ConnectionSource -> String -> Ports.Flags
flagsWithSettings base source address =
    { base | settings = Just (settingsWith source address) }


initWith : Ports.Flags -> Model
initWith flagsValue =
    Tuple.first (Main.initModel flagsValue)


startModel : Model
startModel =
    Tuple.first (Main.initModel flags)


serverStartModel : Model
serverStartModel =
    Tuple.first (Main.initModel serverFlags)


bothStartModel : Model
bothStartModel =
    Tuple.first (Main.initModel bothFlags)


step : Msg -> Model -> Model
step msg model =
    Tuple.first (Main.update msg model)


connected : Model -> Model
connected model =
    step (FromJs (ConnectionState "connected" Nothing)) model


armed : Model -> Model
armed model =
    model |> step WaitPressed


measuring : Model -> Model
measuring model =
    model
        |> connected
        |> armed
        |> step (FromJs (Bytes rowBytes))


serverConnected : Model
serverConnected =
    serverStartModel
        |> step ConnectPressed
        |> connected


serverMeasuring : Model
serverMeasuring =
    serverStartModel
        |> step WaitPressed
        |> connected
        |> step (FromJs (TimedBytes 1000 rowBytes))


createLine : Float -> Float -> Float -> Float -> Model -> Model
createLine x1 y1 x2 y2 model =
    model
        |> step (PointerDown x1 y1)
        |> step (PointerMove x2 y2)
        |> step PointerUp


wrap360 : Float -> Float
wrap360 x =
    x - 360 * toFloat (floor (x / 360))


syntheticRows : Float -> Float -> Array Row
syntheticRows f r =
    let
        p =
            5760 / f * (1 - r / 86400)

        bytesForRow i =
            List.foldl
                (\bit arr ->
                    let
                        n =
                            i * 8 + bit

                        k =
                            floor ((toFloat n * 720 + 300) / p)

                        col =
                            12 + round (wrap360 (100 + toFloat k * p))
                    in
                    case Array.get col arr of
                        Just byte ->
                            Array.set col (Bitwise.or byte (Bitwise.shiftRightBy bit 0x80)) arr

                        Nothing ->
                            arr
                )
                (Array.repeat 384 0)
                (List.range 0 7)
                |> Array.toList
    in
    Array.initialize 375 (\i -> Measurement.makeRow i (bytesForRow i))


sevenRows : Array Row
sevenRows =
    syntheticRows 7 0


eightRows : Array Row
eightRows =
    syntheticRows 8 0


sevenCondition : String
sevenCondition =
    "No.00/00_00:10:28_+27C3  F=8.0"


withPhaseRows : Phase -> Array Row -> String -> Model -> Model
withPhaseRows phase rows condition model =
    { model
        | measurement =
            { phase = phase
            , rows = rows
            , condition = condition
            , warnings = []
            , beats = 3000
            }
    }


replayImage : Int -> List Int
replayImage marker =
    List.repeat marker 0
        ++ [ 0x80 ]
        ++ List.repeat (383 - marker) 0


replayRow : Int -> List Int
replayRow marker =
    [ 0x1D, 0x2A, 0x30, 0x01 ]
        ++ replayImage marker
        ++ [ 0x1D, 0x2F, 0x00 ]


replayMeasurement : Int -> Int -> List Int
replayMeasurement marker textByte =
    [ 0x1B, 0x40, 0x12, 0x41, 0x00, 0x1B, 0x40 ]
        ++ replayRow marker
        ++ replayRow marker
        ++ [ 0x1D, 0x2F, 0x00, 0x1B, 0x40, textByte, 0x00, 0x0A ]


replayM1 : List Int
replayM1 =
    replayMeasurement 10 0x41


replayM2 : List Int
replayM2 =
    replayMeasurement 20 0x42


replayM3 : List Int
replayM3 =
    replayMeasurement 30 0x43


replayAllEncoded : Bytes.Bytes
replayAllEncoded =
    BytesEncode.encode
        (BytesEncode.sequence
            (List.map BytesEncode.unsignedInt8 (replayM1 ++ replayM2 ++ replayM3))
        )


finishPlayback : Model -> Model
finishPlayback model =
    finishPlaybackHelp 1000 model


finishPlaybackHelp : Int -> Model -> Model
finishPlaybackHelp remaining model =
    if model.playing && remaining > 0 then
        finishPlaybackHelp (remaining - 1) (step PlaybackTick model)

    else
        model


loadReplay : Bytes.Bytes -> Model -> Model
loadReplay bytes model =
    finishPlayback (step (FileLoaded bytes) model)


rowBytesList : Array Row -> List (List Int)
rowBytesList rows =
    Array.toList rows
        |> List.map .bytes


suite : Test
suite =
    Test.describe "Main"
        [ Test.test "2回目の測定で measurementId が増え、前の測定線と条件が消える" <|
            \_ ->
                let
                    m1 =
                        measuring startModel

                    id1 =
                        m1.currentMeasurementId

                    m2 =
                        m1
                            |> step (FromJs (Bytes endBytes))
                            |> step (FromJs (TextDecoded id1 " No.00/00_00:10:28_+27C3  F=5.0"))

                    withLine =
                        m2
                            |> step (PointerDown 56 180)
                            |> step (PointerMove 156 180)
                            |> step PointerUp

                    m3 =
                        withLine
                            |> step WaitPressed
                            |> step (FromJs (Bytes rowBytes))
                in
                Expect.equal
                    ( ( True, True )
                    , ( True, "", 0 )
                    , ( 1, Measuring )
                    )
                    ( ( id1 > 0, m3.currentMeasurementId > id1 )
                    , ( withLine.measurement.condition /= "" && List.length withLine.rateLines == 1, m3.measurement.condition, List.length m3.rateLines )
                    , ( Array.length m3.measurement.rows, m3.measurement.phase )
                    )
        , Test.test "未接続からの待機は接続完了で Armed になり、失敗・キャンセルで元に戻る" <|
            \_ ->
                let
                    m0 =
                        startModel

                    m1 =
                        step WaitPressed m0

                    m2 =
                        step (FromJs (ConnectionState "connected" Nothing)) m1

                    ended =
                        measuring m0
                            |> step (FromJs (Bytes endBytes))
                            |> step (FromJs (ConnectionState "disconnected" Nothing))

                    waiting =
                        step WaitPressed ended

                    cancelled =
                        step (FromJs (ConnectionState "disconnected" (Just "NotFoundError"))) (step WaitPressed ended)
                in
                Expect.equal
                    ( ( Disconnected, Connecting, Armed ), ( Ended StoppedEarly, Ended StoppedEarly ) )
                    ( ( m0.connection, m1.connection, m2.measurement.phase )
                    , ( waiting.measurement.phase, cancelled.measurement.phase )
                    )
        , Test.test "保存欄を開いたまま新測定が始まると欄を閉じて通知する" <|
            \_ ->
                let
                    m1 =
                        measuring startModel
                            |> step (FromJs (Bytes endBytes))
                            |> step (OpenSaveDialog Time.utc (Time.millisToPosix 0))

                    opened =
                        m1.saveDialog

                    afterStart =
                        m1
                            |> step WaitPressed
                            |> step (FromJs (Bytes rowBytes))
                in
                Expect.equal
                    ( True, Nothing, Just "新しい測定が始まったため、保存を中止しました" )
                    ( opened /= Nothing, afterStart.saveDialog, afterStart.notice )
        , Test.test "659秒では続き、660秒で TimedOut になりその後の行と終了部は無視される" <|
            \_ ->
                let
                    t0 =
                        Time.millisToPosix 0

                    started =
                        measuring startModel |> step (BeatTime t0)

                    at659 =
                        step (Tick (Time.millisToPosix (659 * 1000))) started

                    at660 =
                        step (Tick (Time.millisToPosix (660 * 1000))) at659

                    afterBytes =
                        at660 |> step (FromJs (Bytes rowBytes)) |> step (FromJs (Bytes endBytes))
                in
                Expect.equal
                    ( ( Measuring, Ended TimedOut ), ( 1, Ended TimedOut ) )
                    ( ( at659.measurement.phase, at660.measurement.phase )
                    , ( Array.length afterBytes.measurement.rows, afterBytes.measurement.phase )
                    )
        , Test.test "10秒の途切れで注意を出し、次の行で消す" <|
            \_ ->
                let
                    t0 =
                        Time.millisToPosix 0

                    started =
                        measuring startModel |> step (BeatTime t0)

                    at9 =
                        step (Tick (Time.millisToPosix 9000)) started

                    at10 =
                        step (Tick (Time.millisToPosix 10000)) at9

                    afterRow =
                        step (FromJs (Bytes rowBytes)) at10
                in
                Expect.equal ( ( False, True ), ( Measuring, False ) )
                    ( ( at9.stale, at10.stale ), ( at10.measurement.phase, afterRow.stale ) )
        , Test.test "保存名の初期値は現地時刻の yyyyMMdd_HHmmss" <|
            \_ ->
                Expect.equal
                    ( "19700101_000000", "19700101_090000" )
                    ( Main.formatTimestamp Time.utc (Time.millisToPosix 0)
                    , Main.formatTimestamp (Time.customZone 540 []) (Time.millisToPosix 0)
                    )
        , Test.test "禁止文字を置換し、前後の空白と末尾のドットを除き、空なら初期値" <|
            \_ ->
                Expect.equal
                    [ "abc_def"
                    , "foo"
                    , "a_b"
                    , "時計_テスト"
                    , "initial"
                    ]
                    [ Main.sanitizeFilename "initial" "  abc/def  "
                    , Main.sanitizeFilename "initial" "  foo...  "
                    , Main.sanitizeFilename "initial" ("a" ++ String.fromChar (Char.fromCode 1) ++ "b")
                    , Main.sanitizeFilename "initial" "時計/テスト"
                    , Main.sanitizeFilename "initial" "  ...  "
                    ]
        , Test.test ".png を重ねない" <|
            \_ ->
                Expect.equal
                    [ "foo.png", "foo.png", "foo.PNG" ]
                    [ Main.finalFilename "initial" "foo"
                    , Main.finalFilename "initial" "foo.png"
                    , Main.finalFilename "initial" "foo.PNG"
                    ]
        , Test.test "測定条件は制御文字と前後の空白を除き、内部は保つ" <|
            \_ ->
                Expect.equal
                    "No.00/00_00:10:28_+27C3  F=5.0"
                    (Main.normalizeCondition " \u{0000}No.00/00_00:10:28_+27C3  F=5.0\u{0000} ")
        , Test.test "打点なし F=0.0 の表示判定" <|
            \_ ->
                Expect.equal ( True, False, False )
                    ( Main.showNoBeats
                        { phase = Ended StoppedEarly, rows = Array.empty, condition = "F=0.0", warnings = [], beats = 3000 }
                        False
                    , Main.showNoBeats
                        { phase = Ended StoppedEarly, rows = Array.empty, condition = "F=5.0", warnings = [], beats = 3000 }
                        False
                    , Main.showNoBeats
                        { phase = Ended StoppedEarly, rows = Array.empty, condition = "F=0.0", warnings = [], beats = 3000 }
                        True
                    )
        , Test.test "Armed中の警告は新測定に引き継がれる" <|
            \_ ->
                let
                    started =
                        startModel
                            |> connected
                            |> armed
                            |> step (FromJs (SerialWarning "serial-error"))
                            |> step (FromJs (Bytes badRowBytes))
                in
                Expect.equal
                    ( Measuring, True, True )
                    ( started.measurement.phase
                    , List.any (\w -> w.code == "serial-error") started.measurement.warnings
                    , List.any (\w -> w.code == "row-header") started.measurement.warnings
                    )
        , Test.test "Ended の結果は終了後に届いたプロトコル警告で変わらない" <|
            \_ ->
                let
                    ended =
                        measuring startModel
                            |> step (FromJs (Bytes endBytes))

                    afterLateData =
                        step (FromJs (Bytes badRowBytes)) ended
                in
                Expect.equal
                    ( [], Ended StoppedEarly )
                    ( afterLateData.measurement.warnings, afterLateData.measurement.phase )
        , Test.test "Ended で届いた serial-error は無視され、次の測定にも残らない" <|
            \_ ->
                let
                    ended =
                        measuring startModel
                            |> step (FromJs (Bytes endBytes))

                    afterBreak =
                        step (FromJs (SerialWarning "serial-error")) ended

                    nextStarted =
                        afterBreak
                            |> step WaitPressed
                            |> step (FromJs (Bytes rowBytes))
                in
                Expect.equal
                    ( ended.measurement, False, Measuring )
                    ( afterBreak.measurement
                    , List.any (\w -> w.code == "serial-error") nextStarted.measurement.warnings
                    , nextStarted.measurement.phase
                    )
        , Test.test "Ended で届いた signals-failed は終了結果を変えず次の測定に引き継がれる" <|
            \_ ->
                let
                    ended =
                        measuring startModel
                            |> step (FromJs (Bytes endBytes))

                    afterSignal =
                        step (FromJs (SerialWarning "signals-failed")) ended

                    nextStarted =
                        afterSignal
                            |> step WaitPressed
                            |> step (FromJs (Bytes rowBytes))
                in
                Expect.equal
                    ( ended.measurement, Measuring, True )
                    ( afterSignal.measurement
                    , nextStarted.measurement.phase
                    , List.any (\w -> w.code == "signals-failed") nextStarted.measurement.warnings
                    )
        , Test.test "Idle と Measuring で届いた serial-error は測定の警告になる" <|
            \_ ->
                let
                    idleWarn =
                        step (FromJs (SerialWarning "serial-error")) startModel

                    measuringWarn =
                        step (FromJs (SerialWarning "serial-error")) (measuring startModel)
                in
                Expect.equal
                    ( True, True )
                    ( List.any (\w -> w.code == "serial-error") idleWarn.measurement.warnings
                    , List.any (\w -> w.code == "serial-error") measuringWarn.measurement.warnings
                    )
        , Test.test "新しく引いた線を選び、一覧で選べ、削除で残りの最後に移る" <|
            \_ ->
                let
                    base =
                        measuring startModel

                    withOne =
                        createLine 100 100 200 100 base

                    withTwo =
                        createLine 100 200 300 200 withOne

                    selectedAfterSelect =
                        step (SelectRateLine 1) withTwo

                    selectedAfterDelete =
                        step (DeleteRateLine 1) selectedAfterSelect

                    withThree =
                        createLine 100 300 300 300 withTwo

                    afterDeleteOther =
                        step (DeleteRateLine 2) withThree

                    afterDeleteSelected =
                        step (DeleteRateLine 3) afterDeleteOther

                    afterSelectRemaining =
                        step (SelectRateLine 1) afterDeleteOther

                    afterDeleteAll =
                        step DeleteAllRateLines withTwo

                    afterDeleteOnlyLine =
                        step (DeleteRateLine 1) withOne
                in
                Expect.all
                    [ \_ ->
                        Expect.equal
                            ( Just 1, Just 2 )
                            ( withOne.selectedRateLineId, withTwo.selectedRateLineId )
                    , \_ ->
                        Expect.equal
                            ( Just 1, Just 2 )
                            ( selectedAfterSelect.selectedRateLineId, selectedAfterDelete.selectedRateLineId )
                    , \_ ->
                        Expect.equal
                            ( [ 1, 3 ], Just 3 )
                            ( List.map .id afterDeleteOther.rateLines, afterDeleteOther.selectedRateLineId )
                    , \_ ->
                        Expect.equal
                            ( Just 1, Just 1 )
                            ( afterDeleteSelected.selectedRateLineId, afterSelectRemaining.selectedRateLineId )
                    , \_ ->
                        Expect.equal
                            ( [], Nothing )
                            ( afterDeleteAll.rateLines, afterDeleteAll.selectedRateLineId )
                    , \_ ->
                        Expect.equal
                            ( [], Nothing )
                            ( afterDeleteOnlyLine.rateLines, afterDeleteOnlyLine.selectedRateLineId )
                    ]
                    ()
        , Test.test "ハンドルを押すかキーで動かすとその線を選ぶ" <|
            \_ ->
                let
                    withTwo =
                        measuring startModel
                            |> createLine 100 100 200 100
                            |> createLine 100 200 300 200

                    afterHandleDown =
                        step (PointerDown 100 100) withTwo

                    afterKey =
                        withTwo
                            |> step (SelectRateLine 2)
                            |> step (RateLineKey 1 True "ArrowRight" False)
                in
                Expect.equal
                    ( ( Just 1, True ), Just 1 )
                    ( ( afterHandleDown.selectedRateLineId, afterHandleDown.dragState /= NotDragging )
                    , afterKey.selectedRateLineId
                    )
        , Test.test "新しい測定とリセットで選択は消える" <|
            \_ ->
                let
                    withLine =
                        measuring startModel
                            |> createLine 100 100 200 100

                    nextMeasurement =
                        withLine
                            |> step (FromJs (Bytes endBytes))
                            |> step WaitPressed
                            |> step (FromJs (Bytes rowBytes))

                    reset =
                        step ResetPressed withLine
                in
                Expect.equal
                    ( ( [], Nothing ), ([], Nothing) )
                    ( ( nextMeasurement.rateLines, nextMeasurement.selectedRateLineId )
                    , ( reset.rateLines, reset.selectedRateLineId )
                    )
        , Test.test "測定中に reconnecting になっても Measuring のまま、待機中なら Armed のまま" <|
            \_ ->
                let
                    measuringReconnecting =
                        serverMeasuring |> step (FromJs (ConnectionState "reconnecting" Nothing))

                    armedReconnecting =
                        serverStartModel
                            |> step WaitPressed
                            |> connected
                            |> step (FromJs (ConnectionState "reconnecting" Nothing))
                in
                Expect.equal
                    ( ( Measuring, Reconnecting ), ( Armed, Reconnecting ) )
                    ( ( measuringReconnecting.measurement.phase, measuringReconnecting.connection )
                    , ( armedReconnecting.measurement.phase, armedReconnecting.connection )
                    )
        , Test.test "reconnecting 中は新しい待機を始められないが、待機の解除と測定の終了はできる" <|
            \_ ->
                let
                    idleReconnecting =
                        serverStartModel |> step (FromJs (ConnectionState "reconnecting" Nothing))

                    afterWait =
                        step WaitPressed idleReconnecting

                    armedReconnecting =
                        serverStartModel
                            |> step WaitPressed
                            |> connected
                            |> step (FromJs (ConnectionState "reconnecting" Nothing))

                    afterDisarm =
                        step WaitPressed armedReconnecting

                    measuringReconnecting =
                        serverMeasuring |> step (FromJs (ConnectionState "reconnecting" Nothing))

                    afterFinish =
                        step WaitPressed measuringReconnecting
                in
                Expect.equal
                    ( ( Reconnecting, Idle ), Idle, Ended StoppedInApp )
                    ( ( afterWait.connection, afterWait.measurement.phase )
                    , afterDisarm.measurement.phase
                    , afterFinish.measurement.phase
                    )
        , Test.test "reconnecting から connected に戻っても、解析途中のデータを捨てない" <|
            \_ ->
                let
                    firstChunk =
                        List.take 200 rowBytes

                    secondChunk =
                        List.drop 200 rowBytes

                    result =
                        serverStartModel
                            |> step WaitPressed
                            |> connected
                            |> step (FromJs (TimedBytes 1000 firstChunk))
                            |> step (FromJs (ConnectionState "reconnecting" Nothing))
                            |> step (FromJs (ConnectionState "connected" Nothing))
                            |> step (FromJs (TimedBytes 1100 secondChunk))
                in
                Expect.equal
                    ( 1, Measuring )
                    ( Array.length result.measurement.rows, result.measurement.phase )
        , Test.test "20分後のTickでは打ち切らず、溜まった終了部で終わる" <|
            \_ ->
                serverMeasuring
                    |> step (FromJs (ConnectionState "reconnecting" Nothing))
                    |> step (Tick (Time.millisToPosix 9999999999))
                    |> step (FromJs (ConnectionState "connected" Nothing))
                    |> step (FromJs (TimedBytes 2600 endBytes))
                    |> (.measurement >> .phase)
                    |> Expect.equal (Ended StoppedEarly)
        , Test.test "溜まったデータの途中で11分を超えたら TimedOut になり、以後の行を加えない" <|
            \_ ->
                let
                    at659999 =
                        step (FromJs (TimedBytes 660999 rowBytes)) serverMeasuring

                    at660000 =
                        step (FromJs (TimedBytes 661000 rowBytes)) at659999
                in
                Expect.equal
                    ( ( 2, Measuring ), ( 2, Ended TimedOut ) )
                    ( ( Array.length at659999.measurement.rows, at659999.measurement.phase )
                    , ( Array.length at660000.measurement.rows, at660000.measurement.phase )
                    )
        , Test.test "Clock で経過時間と「データが届いていません」を判定する" <|
            \_ ->
                let
                    at10999 =
                        step (FromJs (Clock 10999 Nothing)) serverMeasuring

                    at11000 =
                        step (FromJs (Clock 11000 Nothing)) at10999

                    reconnecting =
                        step (FromJs (ConnectionState "reconnecting" Nothing)) at11000
                in
                Expect.equal
                    ( ( False, True, False ), ( 10999, 11000 ) )
                    ( ( at10999.stale, at11000.stale, reconnecting.stale )
                    , ( Time.posixToMillis at10999.now, Time.posixToMillis at11000.now )
                    )
        , Test.test "サーバー接続の後でUSBに切り替えると、Tickで判定する" <|
            \_ ->
                let
                    usbModel =
                        { serverMeasuring | activeSource = Just Usb }

                    at660 =
                        step (Tick (Time.millisToPosix 661000)) usbModel
                in
                Expect.equal
                    ( Ended TimedOut, 661000 )
                    ( at660.measurement.phase, Time.posixToMillis at660.now )
        , Test.test "サーバーを最後に使った状態での生データの再生は、今までどおり動く" <|
            \_ ->
                let
                    replaying =
                        { serverMeasuring | playing = True }

                    afterTick =
                        step (Tick (Time.millisToPosix 661000)) replaying
                in
                Expect.equal
                    ( Measuring, False, 661000 )
                    ( afterTick.measurement.phase, afterTick.stale, Time.posixToMillis afterTick.now )
        , Test.test "reconnecting から disconnected になると、測定は ConnectionLost、待機は Idle" <|
            \_ ->
                let
                    measuringReconnecting =
                        serverMeasuring |> step (FromJs (ConnectionState "reconnecting" Nothing))

                    armedReconnecting =
                        serverStartModel
                            |> step WaitPressed
                            |> connected
                            |> step (FromJs (ConnectionState "reconnecting" Nothing))

                    lost =
                        step (FromJs (ConnectionState "disconnected" Nothing)) measuringReconnecting

                    disarmed =
                        step (FromJs (ConnectionState "disconnected" Nothing)) armedReconnecting
                in
                Expect.equal
                    ( Ended ConnectionLost, Idle )
                    ( lost.measurement.phase, disarmed.measurement.phase )
        , Test.test "接続先が未選択なら、接続で選択画面が開き、connection は Disconnected のまま" <|
            \_ ->
                let
                    afterConnect =
                        step ConnectPressed bothStartModel
                in
                Expect.all
                    [ \_ -> Expect.equal True (afterConnect.connectDialog /= Nothing)
                    , \_ -> Expect.equal Disconnected afterConnect.connection
                    , \_ -> Expect.equal (Just Usb) (Maybe.map .source afterConnect.connectDialog)
                    , \_ -> Expect.equal (Just False) (Maybe.map .thenArm afterConnect.connectDialog)
                    , \_ -> Expect.equal Nothing afterConnect.settings.connectionSource
                    ]
                    ()
        , Test.test "測定待機から開いて確定すると、接続後に Armed になる。キャンセルすると Idle のまま、記憶も変わらない" <|
            \_ ->
                let
                    opened =
                        step WaitPressed bothStartModel

                    confirmed =
                        opened
                            |> step (ConnectSourceSelected Usb)
                            |> step ConnectDialogConfirmed

                    afterConnected =
                        step (FromJs (ConnectionState "connected" Nothing)) confirmed

                    cancelled =
                        step ConnectDialogCancelled opened
                in
                Expect.all
                    [ \_ -> Expect.equal (Just True) (Maybe.map .thenArm opened.connectDialog)
                    , \_ -> Expect.equal Idle opened.measurement.phase
                    , \_ -> Expect.equal (Just Usb) confirmed.settings.connectionSource
                    , \_ -> Expect.equal True confirmed.pendingArm
                    , \_ -> Expect.equal Armed afterConnected.measurement.phase
                    , \_ -> Expect.equal Nothing cancelled.connectDialog
                    , \_ -> Expect.equal Idle cancelled.measurement.phase
                    , \_ -> Expect.equal Nothing cancelled.settings.connectionSource
                    , \_ -> Expect.equal Disconnected cancelled.connection
                    ]
                    ()
        , Test.test "確定すると接続先とアドレスが記憶され、次の接続では選択画面が開かない" <|
            \_ ->
                let
                    confirmed =
                        bothStartModel
                            |> step ConnectPressed
                            |> step (ConnectSourceSelected Server)
                            |> step (ConnectAddressChanged " http://timegrapher.local/ ")
                            |> step ConnectDialogConfirmed

                    disconnected =
                        step (FromJs (ConnectionState "disconnected" Nothing)) confirmed

                    next =
                        step ConnectPressed disconnected
                in
                Expect.all
                    [ \_ -> Expect.equal Nothing confirmed.connectDialog
                    , \_ -> Expect.equal (Just Server) confirmed.settings.connectionSource
                    , \_ -> Expect.equal "timegrapher.local" confirmed.settings.serverAddress
                    , \_ -> Expect.equal (Just Server) confirmed.activeSource
                    , \_ -> Expect.equal Nothing next.connectDialog
                    , \_ -> Expect.equal Connecting next.connection
                    , \_ -> Expect.equal (Just Server) next.activeSource
                    ]
                    ()
        , Test.test "不正なアドレスでは画面を閉じず、error が入り、接続しない" <|
            \_ ->
                let
                    invalid =
                        bothStartModel
                            |> step ConnectPressed
                            |> step (ConnectSourceSelected Server)
                            |> step (ConnectAddressChanged "https://timegrapher.local")
                            |> step ConnectDialogConfirmed
                in
                Expect.all
                    [ \_ -> Expect.equal True (invalid.connectDialog /= Nothing)
                    , \_ -> Expect.equal (Just "https:// では接続できません。ホスト名だけを入力してください。") (Maybe.andThen .error invalid.connectDialog)
                    , \_ -> Expect.equal Disconnected invalid.connection
                    , \_ -> Expect.equal Nothing invalid.settings.connectionSource
                    , \_ -> Expect.equal "" invalid.settings.serverAddress
                    , \_ -> Expect.equal False invalid.pendingArm
                    ]
                    ()
        , Test.test "使える接続先が1つなら、選択画面を省いて記憶する。使えない接続先の記憶がすでにあるときは、上書きしない" <|
            \_ ->
                let
                    usbOnly =
                        step ConnectPressed startModel

                    serverOnly =
                        step ConnectPressed serverStartModel

                    rememberedServer =
                        initWith (flagsWithSettings flags (Just Server) "timegrapher.local")

                    afterConnect =
                        step ConnectPressed rememberedServer
                in
                Expect.all
                    [ \_ -> Expect.equal Nothing usbOnly.connectDialog
                    , \_ -> Expect.equal Connecting usbOnly.connection
                    , \_ -> Expect.equal (Just Usb) usbOnly.settings.connectionSource
                    , \_ -> Expect.equal Nothing serverOnly.connectDialog
                    , \_ -> Expect.equal Connecting serverOnly.connection
                    , \_ -> Expect.equal (Just Server) serverOnly.settings.connectionSource
                    , \_ -> Expect.equal Nothing afterConnect.connectDialog
                    , \_ -> Expect.equal Connecting afterConnect.connection
                    , \_ -> Expect.equal (Just Server) afterConnect.settings.connectionSource
                    , \_ -> Expect.equal "timegrapher.local" afterConnect.settings.serverAddress
                    ]
                    ()
        , Test.test "Connected、Connecting、Reconnecting、再生中は、ChangeSourcePressed が効かない" <|
            \_ ->
                let
                    connectedModel =
                        step (FromJs (ConnectionState "connected" Nothing)) bothStartModel

                    connectingModel =
                        step ConnectPressed (initWith (flagsWithSettings bothFlags (Just Usb) ""))

                    reconnectingModel =
                        step (FromJs (ConnectionState "reconnecting" Nothing))
                            (step (FromJs (ConnectionState "connected" Nothing)) serverStartModel)

                    replayBytes =
                        BytesEncode.encode (BytesEncode.sequence [ BytesEncode.unsignedInt8 0x1D ])

                    playingModel =
                        step (FileLoaded replayBytes) bothStartModel
                in
                Expect.all
                    [ \_ -> Expect.equal Nothing (step ChangeSourcePressed connectedModel).connectDialog
                    , \_ -> Expect.equal Nothing (step ChangeSourcePressed connectingModel).connectDialog
                    , \_ -> Expect.equal Nothing (step ChangeSourcePressed reconnectingModel).connectDialog
                    , \_ -> Expect.equal Nothing (step ChangeSourcePressed playingModel).connectDialog
                    , \_ -> Expect.equal True playingModel.playing
                    ]
                    ()
        , Test.test "USBもサーバーも使えないときだけ Unsupported" <|
            \_ ->
                let
                    init serial server =
                        Tuple.first (Main.initModel { flags | serialSupported = serial, serverSupported = server })

                    check serial server expected =
                        Expect.equal expected (init serial server).connection
                in
                Expect.all
                    [ \_ -> check False False Unsupported
                    , \_ -> check True False Disconnected
                    , \_ -> check False True Disconnected
                    , \_ -> check True True Disconnected
                    ]
                    ()
        , Test.test "生データの再生を始めると、選択画面を閉じる" <|
            \_ ->
                let
                    opened =
                        step ConnectPressed bothStartModel

                    replayBytes =
                        BytesEncode.encode (BytesEncode.sequence [ BytesEncode.unsignedInt8 0x1D ])

                    replaying =
                        step (FileLoaded replayBytes) opened
                in
                Expect.all
                    [ \_ -> Expect.equal True (opened.connectDialog /= Nothing)
                    , \_ -> Expect.equal Nothing replaying.connectDialog
                    , \_ -> Expect.equal True replaying.playing
                    ]
                    ()
        , Test.test "connected になると pi- で始まるエラーと port-lost が消える" <|
            \_ ->
                let
                    withErrors =
                        bothStartModel
                            |> step (FromJs (ErrorCode "pi-unreachable"))
                            |> step (FromJs (ErrorCode "pi-device-missing"))
                            |> step (FromJs (ErrorCode "port-lost"))
                            |> step (FromJs (ErrorCode "serial-error"))

                    connectedModel =
                        step (FromJs (ConnectionState "connected" Nothing)) withErrors
                in
                Expect.equal [ "serial-error" ] connectedModel.errors
        , Test.test "サーバー接続・Connected・Idle・行なし・再生なしで lastMeasurement があれば取り戻せる" <|
            \_ ->
                let
                    base =
                        serverConnected
                            |> step (FromJs (Clock 1000 (Just 0)))
                in
                Expect.equal ( True, Just 0 )
                    ( Main.canRecover base, base.lastMeasurement )
        , Test.test "取り戻せない条件を1つずつ欠くと canRecover が False" <|
            \_ ->
                let
                    base =
                        serverConnected
                            |> step (FromJs (Clock 1000 (Just 0)))

                    usb =
                        { base | activeSource = Just Usb }

                    reconnecting =
                        step (FromJs (ConnectionState "reconnecting" Nothing)) base

                    noLast =
                        step (FromJs (Clock 1000 Nothing)) base

                    armedModel =
                        step WaitPressed base

                    measuringModel =
                        base
                            |> step WaitPressed
                            |> step (FromJs (TimedBytes 1000 rowBytes))

                    ended =
                        measuringModel
                            |> step (FromJs (TimedBytes 2000 endBytes))

                    withRow =
                        let
                            measurement =
                                base.measurement
                        in
                        { base
                            | measurement =
                                { measurement
                                    | rows =
                                        Array.push { index = 0, path = "", separator = False, bytes = [] } measurement.rows
                                }
                        }

                    playing =
                        { base | playing = True }
                in
                Expect.equal
                    [ False, False, False, False, False, False, False, False ]
                    (List.map Main.canRecover
                        [ usb, reconnecting, noLast, armedModel, measuringModel, ended, withRow, playing ]
                    )
        , Test.test "connected 以外の接続状態と新しい接続の開始で lastMeasurement が Nothing になる" <|
            \_ ->
                let
                    base =
                        serverConnected
                            |> step (FromJs (Clock 1000 (Just 0)))

                    afterStates =
                        List.map
                            (\s -> step (FromJs (ConnectionState s Nothing)) base)
                            [ "disconnected", "reconnecting", "connecting", "disconnecting" ]

                    afterConnect =
                        step ConnectPressed { base | connection = Disconnected }
                in
                Expect.equal
                    ( [ Nothing, Nothing, Nothing, Nothing ], Nothing, Connecting )
                    ( List.map .lastMeasurement afterStates, afterConnect.lastMeasurement, afterConnect.connection )
        , Test.test "リセットでは lastMeasurement を消さない" <|
            \_ ->
                let
                    base =
                        serverConnected
                            |> step (FromJs (Clock 1000 (Just 0)))

                    afterReset =
                        step ResetPressed base
                in
                Expect.equal ( Just 0, Idle )
                    ( afterReset.lastMeasurement, afterReset.measurement.phase )
        , Test.test "RecoverPressed は条件を満たすと Armed にして時刻を消し、条件を欠くと何も変えない" <|
            \_ ->
                let
                    base =
                        serverConnected
                            |> step (FromJs (Clock 1000 (Just 0)))

                    ( recovered, _ ) =
                        Main.update RecoverPressed base

                    afterReconnect =
                        recovered
                            |> step (FromJs (ConnectionState "reconnecting" Nothing))
                            |> step (FromJs (ConnectionState "connected" Nothing))

                    unchangedModel =
                        { base | activeSource = Just Usb }

                    ( unchangedResult, unchangedCmd ) =
                        Main.update RecoverPressed unchangedModel
                in
                Expect.equal
                    ( ( Armed, Nothing, Nothing ), ( Armed, unchangedModel, Cmd.none ) )
                    ( ( recovered.measurement.phase, recovered.startTime, recovered.lastDataTime )
                    , ( afterReconnect.measurement.phase, unchangedResult, unchangedCmd )
                    )
        , Test.test "recover の符号化が {\"tag\":\"recover\"}" <|
            \_ ->
                Expect.equal "{\"tag\":\"recover\"}" (Encode.encode 0 Ports.encodeRecover)
        , Test.test "取り戻した測定を現在より1時間前の at の TimedBytes で行ごとに受け取ると、時間切れにならず正常終了して全行がそろう" <|
            \_ ->
                let
                    base =
                        serverConnected
                            |> step (FromJs (Clock 3600000 (Just 0)))

                    recovered =
                        base
                            |> step RecoverPressed
                            |> step (FromJs (ConnectionState "reconnecting" Nothing))
                            |> step (FromJs (ConnectionState "connected" Nothing))
                            |> step (FromJs (Clock 3600000 Nothing))

                    feedRows =
                        List.foldl
                            (\i m -> step (FromJs (TimedBytes (i * 1000) rowBytes)) m)
                            recovered
                            (List.range 0 374)

                    ended =
                        step (FromJs (TimedBytes (375 * 1000) endBytes)) feedRows
                in
                Expect.equal ( 375, Ended Completed )
                    ( Array.length ended.measurement.rows, ended.measurement.phase )
        , Test.test "clock の lastMeasurement はない・null・不正なら Nothing で、clock 自体は有効" <|
            \_ ->
                let
                    decode text =
                        Decode.decodeString Ports.decodeFromJs text
                in
                Expect.equal
                    [ Ok (Clock 1000 (Just 0))
                    , Ok (Clock 1000 (Just 436))
                    , Ok (Clock 1000 Nothing)
                    , Ok (Clock 1000 Nothing)
                    , Ok (Clock 1000 Nothing)
                    , Ok (Clock 1000 Nothing)
                    , Ok (Clock 1000 Nothing)
                    ]
                    [ decode "{\"tag\":\"clock\",\"now\":1000,\"lastMeasurement\":0}"
                    , decode "{\"tag\":\"clock\",\"now\":1000,\"lastMeasurement\":436}"
                    , decode "{\"tag\":\"clock\",\"now\":1000,\"lastMeasurement\":null}"
                    , decode "{\"tag\":\"clock\",\"now\":1000}"
                    , decode "{\"tag\":\"clock\",\"now\":1000,\"lastMeasurement\":-1}"
                    , decode "{\"tag\":\"clock\",\"now\":1000,\"lastMeasurement\":1.5}"
                    , decode "{\"tag\":\"clock\",\"now\":1000,\"lastMeasurement\":\"1\"}"
                    ]
        , Test.test "pi-recover-gone は connected で消える" <|
            \_ ->
                let
                    errored =
                        serverConnected
                            |> step (FromJs (ErrorCode "pi-recover-gone"))

                    reconnected =
                        step (FromJs (ConnectionState "connected" Nothing)) errored
                in
                Expect.equal ( [ "pi-recover-gone" ], [] )
                    ( errored.errors, reconnected.errors )
        , Test.test "7振動チェックは行があり Measuring 以外なら条件文によらず使える" <|
            \_ ->
                let
                    conditions =
                        [ sevenCondition
                        , "No.00/00_00:10:28_+27C3  F=6.0"
                        , ""
                        ]

                    models =
                        List.concatMap
                            (\condition ->
                                [ withPhaseRows (Ended Completed) sevenRows condition startModel
                                , withPhaseRows Armed sevenRows condition startModel
                                , withPhaseRows Idle sevenRows condition startModel
                                ]
                            )
                            conditions
                in
                Expect.equal (List.repeat (List.length models) True)
                    (List.map Main.canToggleSevenBeat models)
        , Test.test "F=6.0 と条件が空でも7振動に切り替えられる" <|
            \_ ->
                let
                    check condition =
                        let
                            before =
                                withPhaseRows (Ended Completed) sevenRows condition startModel

                            after =
                                step ToggleSevenBeat before

                            converted =
                                SevenBeat.convert before.measurement.rows

                            graph =
                                Main.graphMeasurement after
                        in
                        Expect.all
                            [ \_ -> Expect.equal True (after.sevenBeat /= Nothing)
                            , \_ -> Expect.equal converted after.sevenBeat
                            , \_ -> Expect.equal (Maybe.withDefault Array.empty converted) graph.rows
                            , \_ -> Expect.equal (condition ++ " → 7振動で再計算") graph.condition
                            , \_ -> Expect.equal before.measurement after.measurement
                            ]
                            ()
                in
                Expect.all
                    [ \_ -> check "No.00/00_00:10:28_+27C3  F=6.0"
                    , \_ -> check ""
                    ]
                    ()
        , Test.test "Measuring と行なしでは切り替えられず、ToggleSevenBeat を送っても変わらない" <|
            \_ ->
                let
                    models =
                        [ withPhaseRows Measuring sevenRows sevenCondition startModel
                        , withPhaseRows (Ended Completed) Array.empty sevenCondition startModel
                        , withPhaseRows (Ended Completed) Array.empty "" startModel
                        ]

                    after =
                        List.map (step ToggleSevenBeat) models
                in
                Expect.equal ( [ False, False, False ], models )
                    ( List.map Main.canToggleSevenBeat models, after )
        , Test.test "7振動の行で切り替えると graphMeasurement が変換後になり measurement は変わらない" <|
            \_ ->
                let
                    base =
                        withPhaseRows (Ended Completed) sevenRows sevenCondition startModel

                    after =
                        step ToggleSevenBeat base

                    converted =
                        SevenBeat.convert base.measurement.rows

                    graph =
                        Main.graphMeasurement after
                in
                Expect.all
                    [ \_ -> Expect.equal True (after.sevenBeat /= Nothing)
                    , \_ -> Expect.equal converted after.sevenBeat
                    , \_ -> Expect.equal (Maybe.withDefault Array.empty converted) graph.rows
                    , \_ -> Expect.equal (sevenCondition ++ " → 7振動で再計算") graph.condition
                    , \_ -> Expect.equal base.measurement after.measurement
                    ]
                    ()
        , Test.test "7振動表示をもう一度切り替えると元に戻る" <|
            \_ ->
                let
                    base =
                        withPhaseRows (Ended Completed) sevenRows sevenCondition startModel

                    after =
                        base
                            |> step ToggleSevenBeat
                            |> step ToggleSevenBeat
                in
                Expect.equal ( Nothing, after.measurement )
                    ( after.sevenBeat, Main.graphMeasurement after )
        , Test.test "7振動でない行では切り替わらず、見つからない旨を通知する" <|
            \_ ->
                let
                    base =
                        withPhaseRows (Ended Completed) eightRows sevenCondition startModel

                    after =
                        step ToggleSevenBeat base
                in
                Expect.equal
                    ( Nothing
                    , Just "7振動の並びが見つかりませんでした。元のグラフを表示しています。"
                    )
                    ( after.sevenBeat, after.notice )
        , Test.test "測定線は表示ごとに分かれ、切り替えて戻すと元に戻る" <|
            \_ ->
                let
                    base =
                        withPhaseRows (Ended Completed) sevenRows sevenCondition startModel

                    withA =
                        createLine 100 100 200 100 base

                    on =
                        step ToggleSevenBeat withA

                    withB =
                        createLine 100 200 300 200 on

                    off =
                        step ToggleSevenBeat withB

                    onAgain =
                        step ToggleSevenBeat off
                in
                Expect.all
                    [ \_ ->
                        Expect.equal [ [ 1 ], [], [ 2 ], [ 1 ], [ 2 ] ]
                            (List.map (\m -> List.map .id m.rateLines) [ withA, on, withB, off, onAgain ])
                    , \_ -> Expect.equal withA.rateLines on.otherRateLines
                    , \_ -> Expect.equal withB.rateLines onAgain.rateLines
                    ]
                    ()
        , Test.test "オンの間にすべて削除しても、オフに戻すと元の線が残っている" <|
            \_ ->
                let
                    base =
                        withPhaseRows (Ended Completed) sevenRows sevenCondition startModel

                    withA =
                        createLine 100 100 200 100 base

                    deleted =
                        withA
                            |> step ToggleSevenBeat
                            |> step DeleteAllRateLines

                    off =
                        step ToggleSevenBeat deleted
                in
                Expect.equal ( withA.rateLines, withA.rateLines )
                    ( off.rateLines, deleted.otherRateLines )
        , Test.test "切り替えると選択とドラッグは解除される" <|
            \_ ->
                let
                    base =
                        withPhaseRows (Ended Completed) sevenRows sevenCondition startModel

                    draggingA =
                        base
                            |> createLine 100 100 200 100
                            |> step (SelectRateLine 1)
                            |> step (PointerDown 100 100)

                    on =
                        step ToggleSevenBeat draggingA

                    draggingB =
                        on
                            |> createLine 100 200 300 200
                            |> step (SelectRateLine 2)
                            |> step (PointerDown 100 200)

                    off =
                        step ToggleSevenBeat draggingB
                in
                Expect.equal [ ( Nothing, NotDragging ), ( Nothing, NotDragging ) ]
                    [ ( on.selectedRateLineId, on.dragState )
                    , ( off.selectedRateLineId, off.dragState )
                    ]
        , Test.test "オンのまま新しい測定の最初の行を受信するとオフになり、両方の線が消える" <|
            \_ ->
                let
                    base =
                        withPhaseRows (Ended Completed) sevenRows sevenCondition (connected startModel)

                    onWithLines =
                        base
                            |> createLine 100 100 200 100
                            |> step ToggleSevenBeat
                            |> createLine 100 200 300 200

                    afterRow =
                        onWithLines
                            |> step WaitPressed
                            |> step (FromJs (Bytes rowBytes))
                in
                Expect.equal ( Nothing, [], [] )
                    ( afterRow.sevenBeat, afterRow.rateLines, afterRow.otherRateLines )
        , Test.test "オンのままリセットするとオフになり、両方の線が消える" <|
            \_ ->
                let
                    base =
                        withPhaseRows (Ended Completed) sevenRows sevenCondition startModel

                    onWithLines =
                        base
                            |> createLine 100 100 200 100
                            |> step ToggleSevenBeat
                            |> createLine 100 200 300 200

                    reset =
                        step ResetPressed onWithLines
                in
                Expect.equal ( Nothing, [], [] )
                    ( reset.sevenBeat, reset.rateLines, reset.otherRateLines )
        , Test.test "オンのまま再生を始めると、最初の行を待たずにオフになり、両方の線と選択が消える" <|
            \_ ->
                let
                    base =
                        withPhaseRows (Ended Completed) sevenRows sevenCondition bothStartModel

                    onWithLines =
                        base
                            |> createLine 100 100 200 100
                            |> step ToggleSevenBeat
                            |> createLine 100 200 300 200
                            |> step (SelectRateLine 2)

                    replayed =
                        step (FileLoaded (BytesEncode.encode (BytesEncode.sequence []))) onWithLines

                    graph =
                        Main.graphMeasurement replayed
                in
                Expect.all
                    [ \_ -> Expect.equal Nothing replayed.sevenBeat
                    , \_ -> Expect.equal [] replayed.rateLines
                    , \_ -> Expect.equal [] replayed.otherRateLines
                    , \_ -> Expect.equal Nothing replayed.selectedRateLineId
                    , \_ -> Expect.equal True replayed.playing
                    , \_ -> Expect.equal base.measurement.rows graph.rows
                    , \_ -> Expect.equal sevenCondition graph.condition
                    ]
                    ()
        , Test.test "行のない再生が終わっても7振動表示は戻らず、元のグラフのままになる" <|
            \_ ->
                let
                    base =
                        withPhaseRows (Ended Completed) sevenRows sevenCondition bothStartModel

                    onWithLines =
                        base
                            |> createLine 100 100 200 100
                            |> step ToggleSevenBeat
                            |> createLine 100 200 300 200

                    replayBytes =
                        BytesEncode.encode (BytesEncode.sequence [ BytesEncode.unsignedInt8 0x1D ])

                    finished =
                        onWithLines
                            |> step (FileLoaded replayBytes)
                            |> step PlaybackTick

                    graph =
                        Main.graphMeasurement finished
                in
                Expect.all
                    [ \_ -> Expect.equal False finished.playing
                    , \_ -> Expect.equal Nothing finished.sevenBeat
                    , \_ -> Expect.equal [] finished.rateLines
                    , \_ -> Expect.equal [] finished.otherRateLines
                    , \_ -> Expect.equal base.measurement.rows graph.rows
                    , \_ -> Expect.equal sevenCondition graph.condition
                    ]
                    ()
        , Test.test "受信した測定は3000打点で、7振動表示のときだけ2625打点になる" <|
            \_ ->
                let
                    base =
                        withPhaseRows (Ended Completed) sevenRows sevenCondition startModel

                    on =
                        step ToggleSevenBeat base

                    off =
                        step ToggleSevenBeat on

                    earlyBase =
                        withPhaseRows (Ended StoppedEarly) sevenRows sevenCondition startModel

                    earlyOn =
                        step ToggleSevenBeat earlyBase
                in
                Expect.equal ( ( 3000, 2625 ), ( 3000, 2625 ) )
                    ( ( base.measurement.beats, (Main.graphMeasurement on).beats )
                    , ( (Main.graphMeasurement off).beats, (Main.graphMeasurement earlyOn).beats )
                    )
        , Test.test "7振動表示では測定線の作成・ドラッグ・キー操作の端が2625で止まる" <|
            \_ ->
                let
                    base =
                        withPhaseRows (Ended Completed) sevenRows sevenCondition startModel

                    offLine =
                        createLine 56 180 3066 180 base

                    onBase =
                        step ToggleSevenBeat base

                    onLine =
                        createLine 56 180 3066 180 onBase

                    onLineId =
                        List.head onLine.rateLines |> Maybe.map .id |> Maybe.withDefault 0

                    dragged =
                        onLine
                            |> step (PointerDown 2681 180)
                            |> step (PointerMove 2900 180)
                            |> step PointerUp

                    keyedRight =
                        onLine
                            |> step (SelectRateLine onLineId)
                            |> step (RateLineKey onLineId False "ArrowRight" True)

                    keyedLeft =
                        keyedRight
                            |> step (RateLineKey onLineId False "ArrowLeft" True)

                    endBeat m =
                        List.head m.rateLines |> Maybe.map .end |> Maybe.map .beat
                in
                Expect.equal
                    ( ( Just 3000, Just 2625 )
                    , ( Just 2625, Just 2625 )
                    , ( Just 2625, Just 2615 )
                    )
                    ( ( endBeat offLine, endBeat onLine )
                    , ( endBeat dragged, endBeat keyedRight )
                    , ( endBeat keyedRight, endBeat keyedLeft )
                    )
        , Test.test "3回分のファイルは最後の測定から再生し、前の測定へ切り替えられる" <|
            \_ ->
                let
                    loaded =
                        loadReplay replayAllEncoded startModel

                    summary m =
                        Maybe.map (\r -> ( Array.length r.measurements, r.index )) m.replay

                    selected =
                        Maybe.andThen (\r -> Array.get r.index r.measurements) loaded.replay

                    second =
                        finishPlayback (step (ReplayMeasurement 1) loaded)

                    first =
                        finishPlayback (step (ReplayMeasurement 0) second)
                in
                Expect.equal
                    ( ( Just ( 3, 2 ), Just replayM3, [ replayImage 30, replayImage 30 ] )
                    , ( Just ( 3, 1 ), [ replayImage 20, replayImage 20 ] )
                    , ( Just ( 3, 0 ), [ replayImage 10, replayImage 10 ] )
                    )
                    ( ( summary loaded, selected, rowBytesList loaded.measurement.rows )
                    , ( summary second, rowBytesList second.measurement.rows )
                    , ( summary first, rowBytesList first.measurement.rows )
                    )
        , Test.test "ReplayMeasurement は範囲外・再生中・Connected ではモデルを変えない" <|
            \_ ->
                let
                    loaded =
                        loadReplay replayAllEncoded startModel

                    playing =
                        step (FileLoaded replayAllEncoded) loaded

                    connectedModel =
                        connected loaded
                in
                Expect.equal ( ( loaded, loaded ), ( playing, connectedModel ) )
                    ( ( step (ReplayMeasurement 3) loaded, step (ReplayMeasurement -1) loaded )
                    , ( step (ReplayMeasurement 1) playing, step (ReplayMeasurement 1) connectedModel )
                    )
        , Test.test "測定を切り替えると7振動表示と両方の測定線が消える" <|
            \_ ->
                let
                    loaded =
                        loadReplay replayAllEncoded startModel

                    base =
                        withPhaseRows (Ended Completed) sevenRows sevenCondition loaded

                    onWithLines =
                        base
                            |> createLine 100 100 200 100
                            |> step ToggleSevenBeat
                            |> createLine 100 200 300 200

                    switched =
                        step (ReplayMeasurement 1) onWithLines
                in
                Expect.all
                    [ \_ -> Expect.equal True (onWithLines.sevenBeat /= Nothing)
                    , \_ ->
                        Expect.equal True
                            (not (List.isEmpty onWithLines.rateLines) || not (List.isEmpty onWithLines.otherRateLines))
                    , \_ -> Expect.equal Nothing switched.sevenBeat
                    , \_ -> Expect.equal [] switched.rateLines
                    , \_ -> Expect.equal [] switched.otherRateLines
                    , \_ -> Expect.equal Nothing switched.selectedRateLineId
                    , \_ -> Expect.equal True switched.playing
                    , \_ -> Expect.equal (Just 1) (Maybe.map .index switched.replay)
                    ]
                    ()
        , Test.test "リセットで再生の選択が消え、待機だけでは残り、最初の行で消える" <|
            \_ ->
                let
                    loaded =
                        loadReplay replayAllEncoded startModel

                    reset =
                        step ResetPressed loaded

                    waiting =
                        loaded
                            |> step WaitPressed
                            |> step (FromJs (ConnectionState "connected" Nothing))

                    afterRow =
                        step (FromJs (Bytes rowBytes)) waiting
                in
                Expect.equal ( Nothing, True, Nothing )
                    ( reset.replay, waiting.replay /= Nothing, afterRow.replay )
        , Test.test "行のないファイルではreplayがNothingで、今までどおり終わる" <|
            \_ ->
                let
                    loaded =
                        loadReplay replayAllEncoded startModel

                    rowless =
                        BytesEncode.encode (BytesEncode.sequence [ BytesEncode.unsignedInt8 0x1D ])

                    started =
                        step (FileLoaded rowless) loaded

                    finished =
                        finishPlayback started
                in
                Expect.all
                    [ \_ -> Expect.equal Nothing started.replay
                    , \_ -> Expect.equal Nothing finished.replay
                    , \_ -> Expect.equal False finished.playing
                    , \_ -> Expect.equal loaded.measurement.rows finished.measurement.rows
                    ]
                    ()
        ]
