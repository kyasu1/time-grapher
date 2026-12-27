module MainTest exposing (suite)

import Array
import Expect
import Main exposing (Model)
import Msg exposing (DragState(..), Msg(..))
import Ports exposing (FromJs(..))
import Test exposing (Test)
import Time
import Types exposing (Connection(..), ConnectionSource(..), EndReason(..), Phase(..))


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


startModel : Model
startModel =
    Tuple.first (Main.initModel flags)


serverStartModel : Model
serverStartModel =
    Tuple.first (Main.initModel serverFlags)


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
                        { phase = Ended StoppedEarly, rows = Array.empty, condition = "F=0.0", warnings = [] }
                        False
                    , Main.showNoBeats
                        { phase = Ended StoppedEarly, rows = Array.empty, condition = "F=5.0", warnings = [] }
                        False
                    , Main.showNoBeats
                        { phase = Ended StoppedEarly, rows = Array.empty, condition = "F=0.0", warnings = [] }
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
                        step (FromJs (Clock 10999)) serverMeasuring

                    at11000 =
                        step (FromJs (Clock 11000)) at10999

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
        ]
