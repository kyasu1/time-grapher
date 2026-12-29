module Main exposing
    ( main
    , Model
    , initModel
    , update
    , formatTimestamp
    , sanitizeFilename
    , finalFilename
    , normalizeCondition
    , showNoBeats
    , tabTitle
    , canRecover
    , canToggleSevenBeat
    , graphMeasurement
    )

import Array exposing (Array)
import Browser
import Browser.Dom as Dom
import Bytes
import Bytes.Decode as BytesDecode
import ConnectionChoice
import File
import Geometry
import Json.Decode
import Measurement
import Msg exposing (ConnectDialog, DragState(..), Msg(..), SaveDialog)
import Ports exposing (FromJs(..))
import Protocol
import RateLine
import Replay
import Settings
import SevenBeat
import Task
import Time
import Types exposing (Connection(..), ConnectionSource(..), EndReason(..), Event(..), Measurement, Orientation(..), Phase(..), Point, PrintPosition, RateLine, Row, Settings, Warning)
import View


type alias Model =
    { title : String
    , connection : Connection
    , activeSource : Maybe ConnectionSource
    , environment : ConnectionChoice.Environment
    , copySupported : Bool
    , connectDialog : Maybe ConnectDialog
    , measurement : Measurement
    , settings : Settings
    , parser : Protocol.Parser
    , rateLines : List RateLine
    , otherRateLines : List RateLine
    , sevenBeat : Maybe (Array Row)
    , replay : Maybe { measurements : Array (List Int), index : Int }
    , selectedRateLineId : Maybe Int
    , nextRateLineId : Int
    , nextMeasurementId : Int
    , currentMeasurementId : Int
    , startTime : Maybe Time.Posix
    , lastDataTime : Maybe Time.Posix
    , lastMeasurement : Maybe Int
    , now : Time.Posix
    , stale : Bool
    , dragState : DragState
    , saveDialog : Maybe SaveDialog
    , captureBytes : Int
    , captureFull : Bool
    , notice : Maybe String
    , finishNotice : Maybe String
    , playing : Bool
    , playbackQueue : List (List Int)
    , serialSupported : Bool
    , errors : List String
    , anyBeats : Bool
    , pendingArm : Bool
    , pendingWarnings : List Warning
    }


main : Program Json.Decode.Value Model Msg
main =
    Browser.application
        { init = \flags _ _ -> init flags
        , update = update
        , subscriptions = subscriptions
        , onUrlChange = \_ -> NoOp
        , onUrlRequest = \_ -> NoOp
        , view = \m -> { title = currentTabTitle m, body = [ View.view (viewModel m) ] }
        }


init : Json.Decode.Value -> ( Model, Cmd Msg )
init flagsValue =
    let
        flags =
            Json.Decode.decodeValue Ports.decodeFlags flagsValue
                |> Result.withDefault
                    { serialSupported = False
                    , grantedPortCount = 0
                    , settings = Nothing
                    , serverSupported = False
                    , servedFrom = Nothing
                    , copySupported = True
                    }
    in
    initModel flags


initModel : Ports.Flags -> ( Model, Cmd Msg )
initModel flags =
    let
        settings =
            Maybe.withDefault Settings.default flags.settings

        environment =
            { serialSupported = flags.serialSupported
            , serverSupported = flags.serverSupported
            , servedFrom = flags.servedFrom
            }

        model =
            { title = ""
            , connection =
                if flags.serialSupported || flags.serverSupported then
                    Disconnected

                else
                    Unsupported
            , activeSource = Nothing
            , environment = environment
            , copySupported = flags.copySupported
            , connectDialog = Nothing
            , measurement = Measurement.initial
            , settings = settings
            , parser = Protocol.initial
            , rateLines = []
            , otherRateLines = []
            , sevenBeat = Nothing
            , replay = Nothing
            , selectedRateLineId = Nothing
            , nextRateLineId = 1
            , nextMeasurementId = 1
            , currentMeasurementId = 0
            , startTime = Nothing
            , lastDataTime = Nothing
            , lastMeasurement = Nothing
            , now = Time.millisToPosix 0
            , stale = False
            , dragState = NotDragging
            , saveDialog = Nothing
            , captureBytes = 0
            , captureFull = False
            , notice = Nothing
            , finishNotice = Nothing
            , playing = False
            , playbackQueue = []
            , serialSupported = flags.serialSupported
            , errors = []
            , anyBeats = False
            , pendingArm = False
            , pendingWarnings = []
            }
    in
    case ConnectionChoice.startup environment flags.grantedPortCount settings of
        ConnectionChoice.Wait ->
            ( model, Cmd.none )

        ConnectionChoice.ConnectUsb { remember } ->
            let
                updatedSettings =
                    if remember then
                        { settings | connectionSource = Just Usb }

                    else
                        settings

                updatedModel =
                    { model | activeSource = Just Usb, settings = updatedSettings }
            in
            ( updatedModel
            , Cmd.batch
                [ Ports.toJs (Ports.encodeConnect { mode = "granted", source = Usb, address = Nothing })
                , if remember then
                    Ports.toJs (Ports.encodeSaveSettings updatedSettings)

                  else
                    Cmd.none
                ]
            )

        ConnectionChoice.ConnectServer address ->
            ( { model | activeSource = Just Server }
            , Ports.toJs (Ports.encodeConnect { mode = "granted", source = Server, address = Just address })
            )


viewModel : Model -> View.ViewModel
viewModel m =
    let
        elapsedSeconds =
            case ( m.measurement.phase, m.startTime ) of
                ( Measuring, Just start ) ->
                    Just (max 0 ((Time.posixToMillis m.now - Time.posixToMillis start) // 1000))

                _ ->
                    Nothing

        previewLine =
            case m.dragState of
                Creating { start, current } ->
                    RateLine.create 0 m.settings.orientation m.settings.scale (graphMeasurement m).beats start current

                _ ->
                    Nothing
    in
    { title = m.title
    , connection = m.connection
    , activeSource = m.activeSource
    , environment = m.environment
    , copySupported = m.copySupported
    , connectDialog = m.connectDialog
    , measurement = m.measurement
    , graphMeasurement = graphMeasurement m
    , sevenBeat =
        { checked = m.sevenBeat /= Nothing
        , enabled = canToggleSevenBeat m
        }
    , replay =
        case m.replay of
            Just replay ->
                let
                    count =
                        Array.length replay.measurements
                in
                if count < 2 then
                    Nothing

                else
                    Just
                        { index = replay.index
                        , count = count
                        , enabled = replayAllowed m
                        }

            Nothing ->
                Nothing
    , settings = m.settings
    , rateLines = m.rateLines
    , selectedRateLineId = m.selectedRateLineId
    , saveDialog = m.saveDialog
    , captureBytes = m.captureBytes
    , captureFull = m.captureFull
    , notice = m.notice
    , finishNotice = m.finishNotice
    , stale = m.stale
    , playing = m.playing
    , serialSupported = m.serialSupported
    , errors = m.errors
    , noBeats = showNoBeats m.measurement m.anyBeats
    , elapsedSeconds = elapsedSeconds
    , previewLine = previewLine
    , warnings = mergeWarnings m.measurement.warnings m.pendingWarnings
    , canRecover = canRecover m
    }


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Ports.fromJs
            (\value ->
                case Json.Decode.decodeValue Ports.decodeFromJs value of
                    Ok fromJs ->
                        FromJs fromJs

                    Err _ ->
                        NoOp
            )
        , Time.every 1000 Tick
        , if model.playing then
            Time.every 50 (\_ -> PlaybackTick)

          else
            Sub.none
        ]


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none )

        FromJs fromJs ->
            handleFromJs fromJs model

        ConnectPressed ->
            connectOrDialog False model

        DisconnectPressed ->
            if model.playing || (model.connection /= Connected && model.connection /= Connecting && model.connection /= Reconnecting) then
                ( model, Cmd.none )

            else
                ( { model | connection = Disconnecting, pendingArm = False }
                , Ports.toJs Ports.encodeDisconnect
                )

        ChangeSourcePressed ->
            if model.playing || model.connection /= Disconnected || model.connectDialog /= Nothing then
                ( model, Cmd.none )

            else
                openConnectDialog False
                    (ConnectionChoice.effectiveSource model.environment model.settings)
                    (ConnectionChoice.effectiveAddress model.environment model.settings)
                    model

        ConnectSourceSelected source ->
            case model.connectDialog of
                Nothing ->
                    ( model, Cmd.none )

                Just dialog ->
                    if ConnectionChoice.usable model.environment source then
                        ( { model | connectDialog = Just { dialog | source = source, error = Nothing } }
                        , Cmd.none
                        )

                    else
                        ( model, Cmd.none )

        ConnectAddressChanged text ->
            case model.connectDialog of
                Nothing ->
                    ( model, Cmd.none )

                Just dialog ->
                    ( { model | connectDialog = Just { dialog | address = text, error = Nothing } }
                    , Cmd.none
                    )

        ConnectDialogConfirmed ->
            confirmConnectDialog model

        ConnectDialogCancelled ->
            ( { model | connectDialog = Nothing }, Cmd.none )

        WaitPressed ->
            waitPressed model

        ResetPressed ->
            resetModel model

        RecoverPressed ->
            recoverPressed model

        TitleChanged t ->
            let
                updated =
                    { model | title = t }
            in
            ( updated, Ports.toJs (Ports.encodeSetDocumentTitle (currentTabTitle updated)) )

        SetOrientation o ->
            saveSetting model (\s -> { s | orientation = o })

        SetScale scale ->
            saveSetting model (\s -> { s | scale = scale })

        ToggleAutoScroll ->
            saveSetting model (\s -> { s | autoScroll = not s.autoScroll })

        ToggleSevenBeat ->
            toggleSevenBeat model

        ToggleShowTicks ->
            saveSetting model (\s -> { s | showTicks = not s.showTicks })

        ToggleShowRateLines ->
            saveSetting model (\s -> { s | showRateLines = not s.showRateLines })

        ToggleNotifyFinish ->
            saveSetting model (\s -> { s | notifyFinish = not s.notifyFinish })

        ToggleAutoConnect ->
            saveSetting model (\s -> { s | autoConnect = not s.autoConnect })

        SetPrintPosition p ->
            saveSetting model (\s -> { s | printPosition = p })

        SavePressed ->
            openSaveDialog model

        OpenSaveDialog zone posix ->
            if Array.isEmpty model.measurement.rows then
                ( model, Cmd.none )

            else
                let
                    initial =
                        formatTimestamp zone posix
                in
                ( { model | saveDialog = Just { filename = initial, initial = initial } }
                , Task.attempt (\_ -> NoOp) (Dom.focus "save-filename")
                )

        SaveFilenameChanged f ->
            ( { model | saveDialog = Maybe.map (\d -> { d | filename = f }) model.saveDialog }
            , Cmd.none
            )

        SaveDialogCancelled ->
            ( { model | saveDialog = Nothing }, Cmd.none )

        SaveDialogConfirmed ->
            case model.saveDialog of
                Just d ->
                    if Array.isEmpty model.measurement.rows then
                        ( { model | saveDialog = Nothing }, Cmd.none )

                    else
                        ( { model | saveDialog = Nothing }
                        , Ports.toJs (Ports.encodeExportPng "save" (Just (finalFilename d.initial d.filename)))
                        )

                Nothing ->
                    ( model, Cmd.none )

        CopyPressed ->
            if Array.isEmpty model.measurement.rows || not model.copySupported then
                ( model, Cmd.none )

            else
                ( model, Ports.toJs (Ports.encodeExportPng "copy" Nothing) )

        PrintPressed ->
            if Array.isEmpty model.measurement.rows then
                ( model, Cmd.none )

            else
                ( model, Ports.toJs Ports.encodePrint )

        SaveCapturePressed ->
            ( model, Ports.toJs Ports.encodeSaveCapture )

        ClearCapturePressed ->
            ( { model
                | captureBytes = 0
                , captureFull = False
                , errors = removeError "capture-full" model.errors
              }
            , Ports.toJs Ports.encodeClearCapture
            )

        CaptureFileSelected files ->
            if model.playing || (model.connection /= Disconnected && model.connection /= Unsupported) then
                ( model, Cmd.none )

            else
                case Array.toList files of
                    file :: _ ->
                        let
                            lowerName =
                                String.toLower (File.name file)
                        in
                        if File.size file > 4194304 || not (String.endsWith ".bin" lowerName) then
                            ( addError "file-invalid" model, Cmd.none )

                        else
                            ( { model | errors = removeError "file-invalid" model.errors }
                            , Task.perform FileLoaded (File.toBytes file)
                            )

                    [] ->
                        ( model, Cmd.none )

        FileLoaded bytes ->
            startReplay bytes model

        ReplayMeasurement index ->
            replayMeasurement index model

        PlaybackTick ->
            playbackTick model

        Tick posix ->
            if not model.playing && model.activeSource == Just Server then
                ( model, Cmd.none )

            else
                tickUpdate posix model

        BeatTime posix ->
            ( beatTimeUpdate posix model, Cmd.none )

        SelectRateLine id ->
            if List.any (\l -> l.id == id) model.rateLines then
                ( { model | selectedRateLineId = Just id }, Cmd.none )

            else
                ( model, Cmd.none )

        DeleteRateLine id ->
            let
                remaining =
                    List.filter (\l -> l.id /= id) model.rateLines

                selected =
                    if model.selectedRateLineId == Just id then
                        remaining
                            |> List.reverse
                            |> List.head
                            |> Maybe.map .id

                    else
                        model.selectedRateLineId
            in
            ( { model
                | rateLines = remaining
                , selectedRateLineId = selected
                , dragState =
                    case model.dragState of
                        MovingHandle st ->
                            if st.id == id then
                                NotDragging

                            else
                                model.dragState

                        _ ->
                            model.dragState
              }
            , Cmd.none
            )

        DeleteAllRateLines ->
            ( { model | rateLines = [], selectedRateLineId = Nothing, dragState = NotDragging }, Cmd.none )

        PointerDown x y ->
            pointerDown x y model

        PointerMove x y ->
            pointerMove x y model

        PointerUp ->
            pointerUp model

        RateLineKey id isStart key shift ->
            let
                move line =
                    if line.id == id then
                        let
                            endpoint =
                                if isStart then
                                    line.start

                                else
                                    line.end

                            moved =
                                RateLine.moveByKey model.settings.orientation (graphMeasurement model).beats key shift endpoint
                        in
                        if isStart then
                            { line | start = moved }

                        else
                            { line | end = moved }

                    else
                        line
            in
            ( { model
                | rateLines = List.map move model.rateLines
                , selectedRateLineId =
                    if List.any (\l -> l.id == id) model.rateLines then
                        Just id

                    else
                        model.selectedRateLineId
              }
            , Cmd.none
            )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )


saveSetting : Model -> (Settings -> Settings) -> ( Model, Cmd Msg )
saveSetting model f =
    let
        settings =
            f model.settings
    in
    ( { model | settings = settings }, Ports.toJs (Ports.encodeSaveSettings settings) )


waitPressed : Model -> ( Model, Cmd Msg )
waitPressed model =
    if model.playing || model.connection == Unsupported || model.connection == Connecting || model.connection == Disconnecting then
        ( model, Cmd.none )

    else
        case model.measurement.phase of
            Armed ->
                ( { model
                    | measurement = Measurement.disarm model.measurement
                    , stale = False
                    , dragState = NotDragging
                    , pendingWarnings = []
                  }
                , Cmd.none
                )

            Measuring ->
                let
                    ( m2, cmds ) =
                        finishMeasurement StoppedInApp model
                in
                ( m2, Cmd.batch cmds )

            Idle ->
                armOrConnect model

            Ended _ ->
                armOrConnect model


armOrConnect : Model -> ( Model, Cmd Msg )
armOrConnect model =
    case model.connection of
        Connected ->
            armModel model

        Disconnected ->
            connectOrDialog True model

        _ ->
            ( model, Cmd.none )


connectOrDialog : Bool -> Model -> ( Model, Cmd Msg )
connectOrDialog thenArm model =
    if model.playing || model.connection /= Disconnected || model.connectDialog /= Nothing then
        ( model, Cmd.none )

    else
        let
            source =
                ConnectionChoice.effectiveSource model.environment model.settings

            address =
                ConnectionChoice.effectiveAddress model.environment model.settings
        in
        case source of
            Nothing ->
                openConnectDialog thenArm Nothing address model

            Just Usb ->
                connectDirectly thenArm Usb model

            Just Server ->
                if address == "" then
                    openConnectDialog thenArm (Just Server) address model

                else
                    connectDirectly thenArm Server model


openConnectDialog : Bool -> Maybe ConnectionSource -> String -> Model -> ( Model, Cmd Msg )
openConnectDialog thenArm maybeSource address model =
    let
        source =
            case maybeSource of
                Just s ->
                    s

                Nothing ->
                    if model.environment.serialSupported then
                        Usb

                    else
                        Server
    in
    ( { model
        | connectDialog =
            Just
                { source = source
                , address = address
                , thenArm = thenArm
                , error = Nothing
                }
      }
    , Cmd.none
    )


connectDirectly : Bool -> ConnectionSource -> Model -> ( Model, Cmd Msg )
connectDirectly thenArm source model =
    let
        remember =
            model.settings.connectionSource == Nothing

        currentSettings =
            model.settings

        settings =
            if remember then
                { currentSettings | connectionSource = Just source }

            else
                currentSettings

        modelWithSettings =
            { model | settings = settings }

        ( updatedModel, connectCmd ) =
            startConnection "request" thenArm source modelWithSettings
    in
    if remember then
        ( updatedModel
        , Cmd.batch
            [ connectCmd
            , Ports.toJs (Ports.encodeSaveSettings settings)
            ]
        )

    else
        ( updatedModel, connectCmd )


confirmConnectDialog : Model -> ( Model, Cmd Msg )
confirmConnectDialog model =
    case model.connectDialog of
        Nothing ->
            ( model, Cmd.none )

        Just dialog ->
            case dialog.source of
                Usb ->
                    let
                        currentSettings =
                            model.settings

                        settings =
                            { currentSettings | connectionSource = Just Usb }

                        modelWithSettings =
                            { model | settings = settings, connectDialog = Nothing }

                        ( updatedModel, connectCmd ) =
                            startConnection "request" dialog.thenArm Usb modelWithSettings
                    in
                    ( updatedModel
                    , Cmd.batch
                        [ connectCmd
                        , Ports.toJs (Ports.encodeSaveSettings settings)
                        ]
                    )

                Server ->
                    case ConnectionChoice.parseAddress dialog.address of
                        Err message ->
                            ( { model | connectDialog = Just { dialog | error = Just message } }
                            , Cmd.none
                            )

                        Ok address ->
                            let
                                currentSettings =
                                    model.settings

                                settings =
                                    { currentSettings
                                        | connectionSource = Just Server
                                        , serverAddress = address
                                    }

                                modelWithSettings =
                                    { model | settings = settings, connectDialog = Nothing }

                                ( updatedModel, connectCmd ) =
                                    startConnection "request" dialog.thenArm Server modelWithSettings
                            in
                            ( updatedModel
                            , Cmd.batch
                                [ connectCmd
                                , Ports.toJs (Ports.encodeSaveSettings settings)
                                ]
                            )


startConnection : String -> Bool -> ConnectionSource -> Model -> ( Model, Cmd Msg )
startConnection mode thenArm source model =
    let
        ( updatedModel, connectCmd ) =
            beginConnection mode source model
    in
    ( { updatedModel
        | pendingArm = thenArm
        , parser = Protocol.reset updatedModel.parser
        , errors = removeError "port-open-failed" updatedModel.errors
      }
    , connectCmd
    )


beginConnection : String -> ConnectionSource -> Model -> ( Model, Cmd Msg )
beginConnection mode source model =
    let
        address =
            case source of
                Server ->
                    Just (ConnectionChoice.effectiveAddress model.environment model.settings)

                Usb ->
                    Nothing

        sameSource =
            model.activeSource == Just source

        updated =
            { model
                | connection = Connecting
                , activeSource = Just source
                , lastMeasurement = Nothing
                , startTime =
                    if sameSource then
                        model.startTime

                    else
                        Nothing
                , lastDataTime =
                    if sameSource then
                        model.lastDataTime

                    else
                        Nothing
            }
    in
    ( updated
    , Ports.toJs
        (Ports.encodeConnect
            { mode = mode
            , source = source
            , address = address
            }
        )
    )


armModel : Model -> ( Model, Cmd Msg )
armModel model =
    let
        updated =
            { model
                | measurement = Measurement.arm model.measurement
                , parser = Protocol.reset model.parser
                , finishNotice = Nothing
                , notice = Nothing
                , stale = False
                , startTime = Nothing
                , lastDataTime = Nothing
                , pendingArm = False
                , dragState = NotDragging
            }
    in
    ( updated, Ports.toJs (Ports.encodeSetDocumentTitle (tabTitle updated.title)) )


resetModel : Model -> ( Model, Cmd Msg )
resetModel model =
    ( { model
        | measurement = Measurement.initial
        , parser = Protocol.reset model.parser
        , rateLines = []
        , otherRateLines = []
        , sevenBeat = Nothing
        , replay = Nothing
        , selectedRateLineId = Nothing
        , dragState = NotDragging
        , startTime = Nothing
        , lastDataTime = Nothing
        , stale = False
        , saveDialog = Nothing
        , connectDialog = Nothing
        , notice = Nothing
        , finishNotice = Nothing
        , playing = False
        , playbackQueue = []
        , currentMeasurementId = 0
        , anyBeats = False
        , pendingArm = False
        , pendingWarnings = []
      }
    , Ports.toJs (Ports.encodeSetDocumentTitle (tabTitle model.title))
    )


canToggleSevenBeat : Model -> Bool
canToggleSevenBeat model =
    model.measurement.phase
        /= Measuring
        && not (Array.isEmpty model.measurement.rows)


graphMeasurement : Model -> Measurement
graphMeasurement model =
    case model.sevenBeat of
        Just rows ->
            let
                m =
                    model.measurement
            in
            { m
                | rows = rows
                , condition = m.condition ++ " → 7振動で再計算"
                , beats = 2625
            }

        Nothing ->
            model.measurement


toggleSevenBeat : Model -> ( Model, Cmd Msg )
toggleSevenBeat model =
    if not (canToggleSevenBeat model) then
        ( model, Cmd.none )

    else
        case model.sevenBeat of
            Just _ ->
                ( { model
                    | sevenBeat = Nothing
                    , rateLines = model.otherRateLines
                    , otherRateLines = model.rateLines
                    , selectedRateLineId = Nothing
                    , dragState = NotDragging
                  }
                , Cmd.none
                )

            Nothing ->
                case SevenBeat.convert model.measurement.rows of
                    Nothing ->
                        ( { model | notice = Just "7振動の並びが見つかりませんでした。元のグラフを表示しています。" }
                        , Cmd.none
                        )

                    Just converted ->
                        ( { model
                            | sevenBeat = Just converted
                            , rateLines = model.otherRateLines
                            , otherRateLines = model.rateLines
                            , selectedRateLineId = Nothing
                            , dragState = NotDragging
                            , notice = Nothing
                          }
                        , Cmd.none
                        )


canRecover : Model -> Bool
canRecover model =
    model.activeSource
        == Just Server
        && model.connection
        == Connected
        && model.lastMeasurement
        /= Nothing
        && Array.isEmpty model.measurement.rows
        && model.measurement.phase
        == Idle
        && not model.playing


recoverPressed : Model -> ( Model, Cmd Msg )
recoverPressed model =
    if canRecover model then
        let
            ( armedModel, titleCmd ) =
                armModel model
        in
        ( armedModel, Cmd.batch [ titleCmd, Ports.toJs Ports.encodeRecover ] )

    else
        ( model, Cmd.none )


openSaveDialog : Model -> ( Model, Cmd Msg )
openSaveDialog model =
    if Array.isEmpty model.measurement.rows then
        ( model, Cmd.none )

    else
        ( model
        , Task.perform
            (\( zone, posix ) -> OpenSaveDialog zone posix)
            (Task.map2 Tuple.pair Time.here Time.now)
        )


handleFromJs : FromJs -> Model -> ( Model, Cmd Msg )
handleFromJs fromJs model =
    case fromJs of
        ConnectionState state _ ->
            case state of
                "connected" ->
                    let
                        base =
                            { model
                                | connection = Connected
                                , errors =
                                    removePiErrors
                                        (removeErrors [ "port-open-failed", "port-lost" ] model.errors)
                            }
                    in
                    if model.pendingArm && not model.playing then
                        armModel base

                    else
                        ( { base | pendingArm = False }, Cmd.none )

                "disconnected" ->
                    let
                        base =
                            { model
                                | connection = Disconnected
                                , pendingArm = False
                                , stale = False
                                , lastMeasurement = Nothing
                            }
                    in
                    case base.measurement.phase of
                        Measuring ->
                            let
                                ( m2, cmds ) =
                                    finishMeasurement ConnectionLost base
                            in
                            ( m2, Cmd.batch cmds )

                        Armed ->
                            ( { base | measurement = Measurement.disarm base.measurement }, Cmd.none )

                        _ ->
                            ( base, Cmd.none )

                "reconnecting" ->
                    ( { model | connection = Reconnecting, stale = False, lastMeasurement = Nothing }, Cmd.none )

                "connecting" ->
                    ( { model | connection = Connecting, lastMeasurement = Nothing }, Cmd.none )

                "disconnecting" ->
                    ( { model | connection = Disconnecting, lastMeasurement = Nothing }, Cmd.none )

                _ ->
                    ( { model | lastMeasurement = Nothing }, Cmd.none )

        Bytes bytes ->
            let
                ( m2, cmds ) =
                    feedBytes model bytes
            in
            ( { m2 | stale = False }
            , Cmd.batch (cmds ++ [ Task.perform BeatTime Time.now ])
            )

        TimedBytes at bytes ->
            let
                posix =
                    Time.millisToPosix at

                ( afterTick, tickCmds ) =
                    tickUpdate posix model

                ( afterFeed, feedCmds ) =
                    feedBytes afterTick bytes

                afterBeat =
                    beatTimeUpdate posix afterFeed
            in
            ( afterBeat, Cmd.batch (tickCmds :: feedCmds) )

        Clock now lastMeasurement ->
            tickUpdate (Time.millisToPosix now) { model | lastMeasurement = lastMeasurement }

        SerialWarning code ->
            let
                warning =
                    { code = code, count = 1 }
            in
            if model.pendingArm || model.measurement.phase == Armed then
                ( { model | pendingWarnings = mergeWarnings model.pendingWarnings [ warning ] }
                , Cmd.none
                )

            else
                case model.measurement.phase of
                    Ended _ ->
                        if code == "serial-error" then
                            ( model, Cmd.none )

                        else
                            ( { model | pendingWarnings = mergeWarnings model.pendingWarnings [ warning ] }
                            , Cmd.none
                            )

                    _ ->
                        ( { model | measurement = Measurement.addWarning warning model.measurement }
                        , Cmd.none
                        )

        TextDecoded id text ->
            if id == model.currentMeasurementId then
                case model.measurement.phase of
                    Ended _ ->
                        let
                            m2 =
                                model.measurement
                        in
                        ( { model | measurement = { m2 | condition = normalizeCondition text } }
                        , Cmd.none
                        )

                    _ ->
                        ( model, Cmd.none )

            else
                ( model, Cmd.none )

        CaptureSize bytes full ->
            let
                modelWithError =
                    if full then
                        addError "capture-full" model

                    else
                        { model | errors = removeError "capture-full" model.errors }
            in
            ( { modelWithError | captureBytes = bytes, captureFull = full }, Cmd.none )

        ExportDone action ->
            let
                message =
                    if action == "copy" then
                        "コピーしました"

                    else
                        "ダウンロードしました"

                errors =
                    if action == "copy" then
                        removeError "copy-failed" model.errors

                    else
                        removeError "export-failed" model.errors
            in
            ( { model | notice = Just message, errors = errors }, Cmd.none )

        ErrorCode code ->
            ( addError code model, Cmd.none )

        Shortcut action ->
            handleShortcut action model


removeError : String -> List String -> List String
removeError code errors =
    List.filter ((/=) code) errors


removeErrors : List String -> List String -> List String
removeErrors codes errors =
    List.filter (\e -> not (List.member e codes)) errors


removePiErrors : List String -> List String
removePiErrors errors =
    List.filter (\e -> not (String.startsWith "pi-" e)) errors


addError : String -> Model -> Model
addError code model =
    if List.member code model.errors then
        model

    else
        { model | errors = code :: model.errors }


handleShortcut : String -> Model -> ( Model, Cmd Msg )
handleShortcut action model =
    case action of
        "save" ->
            if Array.isEmpty model.measurement.rows then
                ( model, Cmd.none )

            else
                openSaveDialog model

        "copy" ->
            if Array.isEmpty model.measurement.rows || not model.copySupported then
                ( model, Cmd.none )

            else
                ( model, Ports.toJs (Ports.encodeExportPng "copy" Nothing) )

        "print" ->
            if Array.isEmpty model.measurement.rows then
                ( model, Cmd.none )

            else
                ( model, Ports.toJs Ports.encodePrint )

        _ ->
            ( model, Cmd.none )


feedBytes : Model -> List Int -> ( Model, List (Cmd Msg) )
feedBytes model bytes =
    List.foldl
        (\byte ( m, cmds ) ->
            let
                ( parser2, events ) =
                    Protocol.feed m.parser byte

                withParser =
                    { m | parser = parser2 }
            in
            List.foldl
                (\event ( mm, cs ) ->
                    applyEventToModel event mm cs
                )
                ( withParser, cmds )
                events
        )
        ( model, [] )
        bytes


applyEventToModel : Event -> Model -> List (Cmd Msg) -> ( Model, List (Cmd Msg) )
applyEventToModel event model cmds =
    case event of
        RowReceived bytes ->
            case model.measurement.phase of
                Armed ->
                    let
                        id =
                            model.nextMeasurementId

                        measurement =
                            Measurement.applyEvent (RowReceived bytes) model.measurement

                        seededMeasurement =
                            { measurement
                                | warnings = mergeWarnings measurement.warnings model.pendingWarnings
                            }

                        cancelSave =
                            model.saveDialog /= Nothing

                        m2 =
                            { model
                                | measurement = seededMeasurement
                                , nextMeasurementId = id + 1
                                , currentMeasurementId = id
                                , rateLines = []
                                , otherRateLines = []
                                , sevenBeat = Nothing
                                , replay =
                                    if model.playing then
                                        model.replay

                                    else
                                        Nothing
                                , selectedRateLineId = Nothing
                                , startTime = Nothing
                                , lastDataTime = Nothing
                                , stale = False
                                , anyBeats = Measurement.rowHasBeats bytes
                                , saveDialog = Nothing
                                , dragState = NotDragging
                                , pendingWarnings = []
                                , notice =
                                    if cancelSave then
                                        Just "新しい測定が始まったため、保存を中止しました"

                                    else
                                        model.notice
                            }

                        scrollCmd =
                            if model.settings.autoScroll then
                                [ autoScrollCmd model.settings measurement ]

                            else
                                []
                    in
                    ( m2, cmds ++ scrollCmd )

                Measuring ->
                    let
                        before =
                            Array.length model.measurement.rows

                        measurement =
                            Measurement.applyEvent (RowReceived bytes) model.measurement

                        gained =
                            Array.length measurement.rows > before

                        m2 =
                            { model
                                | measurement = measurement
                                , anyBeats = model.anyBeats || (gained && Measurement.rowHasBeats bytes)
                            }

                        scrollCmd =
                            if gained && model.settings.autoScroll then
                                [ autoScrollCmd model.settings measurement ]

                            else
                                []
                    in
                    ( m2, cmds ++ scrollCmd )

                _ ->
                    ( { model | notice = Just "データを受信しましたが、測定待機中ではありません" }, cmds )

        TextLine textBytes ->
            case model.measurement.phase of
                Measuring ->
                    let
                        measurement =
                            Measurement.applyEvent (TextLine textBytes) model.measurement
                    in
                    case measurement.phase of
                        Ended _ ->
                            let
                                m2 =
                                    { model | measurement = measurement, stale = False }

                                ( m3, noticeCmds ) =
                                    applyEndedNotice m2

                                decodeCmd =
                                    Ports.toJs (Ports.encodeDecodeText model.currentMeasurementId textBytes)
                            in
                            ( m3, cmds ++ [ decodeCmd ] ++ noticeCmds )

                        _ ->
                            ( { model | measurement = measurement }, cmds )

                _ ->
                    ( model, cmds )

        ProtocolWarning warning ->
            case model.measurement.phase of
                Armed ->
                    ( { model | pendingWarnings = mergeWarnings model.pendingWarnings [ warning ] }
                    , cmds
                    )

                Measuring ->
                    ( { model | measurement = Measurement.applyEvent (ProtocolWarning warning) model.measurement }
                    , cmds
                    )

                _ ->
                    ( model, cmds )


applyEndedNotice : Model -> ( Model, List (Cmd Msg) )
applyEndedNotice model =
    if model.settings.notifyFinish then
        ( { model | finishNotice = Just "✓ 測定終了" }
        , [ Ports.toJs (Ports.encodeSetDocumentTitle "✓ 測定終了 – Time Grapher") ]
        )

    else
        ( { model | finishNotice = Nothing }, [] )


finishMeasurement : EndReason -> Model -> ( Model, List (Cmd Msg) )
finishMeasurement reason model =
    let
        measurement =
            Measurement.finish reason model.measurement
    in
    if model.measurement.phase == Measuring && measurement.phase /= model.measurement.phase then
        applyEndedNotice { model | measurement = measurement, stale = False }

    else
        ( { model | measurement = measurement, stale = False }, [] )


tickUpdate : Time.Posix -> Model -> ( Model, Cmd Msg )
tickUpdate posix model =
    let
        withNow =
            { model | now = posix }

        withStale =
            if model.playing then
                { withNow | stale = False }

            else if model.measurement.phase == Measuring then
                { withNow | stale = Measurement.isStale posix model.lastDataTime }

            else
                { withNow | stale = False }
    in
    if model.playing then
        ( withStale, Cmd.none )

    else
        case model.measurement.phase of
            Measuring ->
                let
                    afterTimeout =
                        Measurement.checkTimeout posix model.startTime withStale.measurement
                in
                if afterTimeout.phase /= Measuring then
                    let
                        ( m2, cmds ) =
                            finishMeasurement TimedOut withStale
                    in
                    ( m2, Cmd.batch cmds )

                else
                    ( withStale, Cmd.none )

            _ ->
                ( withStale, Cmd.none )


beatTimeUpdate : Time.Posix -> Model -> Model
beatTimeUpdate posix model =
    let
        withNow =
            { model | now = posix }
    in
    if model.playing then
        withNow

    else
        let
            startTime =
                case ( model.measurement.phase, model.startTime ) of
                    ( Measuring, Nothing ) ->
                        Just posix

                    _ ->
                        model.startTime
        in
        { withNow
            | lastDataTime = Just posix
            , startTime = startTime
            , stale = False
        }


playbackTick : Model -> ( Model, Cmd Msg )
playbackTick model =
    if not model.playing then
        ( model, Cmd.none )

    else
        case model.playbackQueue of
            [] ->
                finishReplay model

            chunk :: rest ->
                let
                    ( m2, cmds ) =
                        feedBytes model chunk
                in
                if List.isEmpty rest then
                    let
                        ( m3, endCmds ) =
                            finishReplay { m2 | playbackQueue = [] }
                    in
                    ( m3, Cmd.batch (cmds ++ [ endCmds ]) )

                else
                    ( { m2 | playbackQueue = rest, playing = True }
                    , Cmd.batch cmds
                    )


finishReplay : Model -> ( Model, Cmd Msg )
finishReplay model =
    case model.measurement.phase of
        Measuring ->
            let
                ( m2, cmds ) =
                    finishMeasurement ReplayEnded { model | playing = False, playbackQueue = [] }
            in
            ( m2, Cmd.batch cmds )

        Armed ->
            ( { model
                | playing = False
                , playbackQueue = []
                , measurement = Measurement.disarm model.measurement
                , stale = False
              }
            , Cmd.none
            )

        _ ->
            ( { model | playing = False, playbackQueue = [], stale = False }, Cmd.none )


replayAllowed : Model -> Bool
replayAllowed model =
    not model.playing
        && (model.connection == Disconnected || model.connection == Unsupported)


replayMeasurement : Int -> Model -> ( Model, Cmd Msg )
replayMeasurement index model =
    if not (replayAllowed model) then
        ( model, Cmd.none )

    else
        case model.replay of
            Nothing ->
                ( model, Cmd.none )

            Just replay ->
                if index < 0 || index >= Array.length replay.measurements then
                    ( model, Cmd.none )

                else
                    case Array.get index replay.measurements of
                        Just bytes ->
                            beginReplay bytes
                                { model | replay = Just { replay | index = index } }

                        Nothing ->
                            ( model, Cmd.none )


startReplay : Bytes.Bytes -> Model -> ( Model, Cmd Msg )
startReplay bytes model =
    if not (replayAllowed model) then
        ( model, Cmd.none )

    else
        let
            rawBytes =
                bytesToList bytes

            measurements =
                Replay.split rawBytes
        in
        case measurements of
            [] ->
                beginReplay rawBytes { model | replay = Nothing }

            _ ->
                let
                    array =
                        Array.fromList measurements

                    index =
                        Array.length array - 1
                in
                case Array.get index array of
                    Just measurementBytes ->
                        beginReplay measurementBytes
                            { model
                                | replay =
                                    Just
                                        { measurements = array
                                        , index = index
                                        }
                            }

                    Nothing ->
                        beginReplay rawBytes { model | replay = Nothing }


beginReplay : List Int -> Model -> ( Model, Cmd Msg )
beginReplay bytes model =
    let
        chunks =
            chunksOf 3900 bytes
    in
    ( { model
        | measurement = Measurement.arm model.measurement
        , parser = Protocol.reset model.parser
        , rateLines = []
        , otherRateLines = []
        , sevenBeat = Nothing
        , selectedRateLineId = Nothing
        , playbackQueue = chunks
        , playing = True
        , stale = False
        , startTime = Nothing
        , lastDataTime = Nothing
        , currentMeasurementId = 0
        , dragState = NotDragging
        , finishNotice = Nothing
        , notice = Nothing
        , pendingArm = False
        , pendingWarnings = []
        , connectDialog = Nothing
      }
    , Ports.toJs (Ports.encodeSetDocumentTitle (tabTitle model.title))
    )


pointerDown : Float -> Float -> Model -> ( Model, Cmd Msg )
pointerDown x y model =
    let
        beats =
            (graphMeasurement model).beats
    in
    case RateLine.nearestHandle model.settings.orientation model.settings.scale beats x y model.rateLines of
        Just handle ->
            ( { model | dragState = MovingHandle handle, selectedRateLineId = Just handle.id }, Cmd.none )

        Nothing ->
            let
                p =
                    Geometry.fromScreen model.settings.orientation model.settings.scale beats x y
            in
            ( { model | dragState = Creating { start = p, current = p } }, Cmd.none )


pointerMove : Float -> Float -> Model -> ( Model, Cmd Msg )
pointerMove x y model =
    let
        beats =
            (graphMeasurement model).beats

        p =
            Geometry.fromScreen model.settings.orientation model.settings.scale beats x y
    in
    case model.dragState of
        Creating { start } ->
            ( { model | dragState = Creating { start = start, current = p } }, Cmd.none )

        MovingHandle st ->
            let
                newPoint =
                    Geometry.clampPoint beats
                        { beat = p.beat + st.offsetBeat
                        , column = p.column + st.offsetColumn
                        }
            in
            ( { model | rateLines = RateLine.updateHandle beats st.id st.isStart newPoint model.rateLines }
            , Cmd.none
            )

        NotDragging ->
            ( model, Cmd.none )


pointerUp : Model -> ( Model, Cmd Msg )
pointerUp model =
    let
        beats =
            (graphMeasurement model).beats
    in
    case model.dragState of
        Creating { start, current } ->
            case RateLine.create model.nextRateLineId model.settings.orientation model.settings.scale beats start current of
                Just line ->
                    ( { model
                        | rateLines = model.rateLines ++ [ line ]
                        , selectedRateLineId = Just line.id
                        , nextRateLineId = model.nextRateLineId + 1
                        , dragState = NotDragging
                      }
                    , Cmd.none
                    )

                Nothing ->
                    ( { model | dragState = NotDragging }, Cmd.none )

        _ ->
            ( { model | dragState = NotDragging }, Cmd.none )


autoScrollCmd : Settings -> Measurement -> Cmd Msg
autoScrollCmd settings measurement =
    if settings.autoScroll then
        Dom.getViewportOf "graph-scroll"
            |> Task.andThen
                (\info ->
                    let
                        rows =
                            Array.length measurement.rows

                        latestBeat =
                            toFloat (rows * 8)

                        margin =
                            60
                    in
                    case settings.orientation of
                        Vertical ->
                            let
                                pointY =
                                    Geometry.head + latestBeat

                                targetY =
                                    max 0 (pointY + margin - info.viewport.height)
                            in
                            Dom.setViewportOf "graph-scroll" info.viewport.x targetY

                        Horizontal ->
                            let
                                pointX =
                                    56 + latestBeat

                                targetX =
                                    max 0 (pointX + margin - info.viewport.width)
                            in
                            Dom.setViewportOf "graph-scroll" targetX info.viewport.y
                )
            |> Task.attempt (\_ -> NoOp)

    else
        Cmd.none


currentTabTitle : Model -> String
currentTabTitle model =
    case model.finishNotice of
        Just _ ->
            "✓ 測定終了 – Time Grapher"

        Nothing ->
            tabTitle model.title


tabTitle : String -> String
tabTitle title =
    let
        trimmed =
            String.trim title
    in
    if String.isEmpty trimmed then
        "Time Grapher"

    else
        trimmed ++ " – Time Grapher"


formatTimestamp : Time.Zone -> Time.Posix -> String
formatTimestamp zone posix =
    String.padLeft 4 '0' (String.fromInt (Time.toYear zone posix))
        ++ String.padLeft 2 '0' (String.fromInt (monthNumber (Time.toMonth zone posix)))
        ++ String.padLeft 2 '0' (String.fromInt (Time.toDay zone posix))
        ++ "_"
        ++ String.padLeft 2 '0' (String.fromInt (Time.toHour zone posix))
        ++ String.padLeft 2 '0' (String.fromInt (Time.toMinute zone posix))
        ++ String.padLeft 2 '0' (String.fromInt (Time.toSecond zone posix))


monthNumber : Time.Month -> Int
monthNumber month =
    case month of
        Time.Jan ->
            1

        Time.Feb ->
            2

        Time.Mar ->
            3

        Time.Apr ->
            4

        Time.May ->
            5

        Time.Jun ->
            6

        Time.Jul ->
            7

        Time.Aug ->
            8

        Time.Sep ->
            9

        Time.Oct ->
            10

        Time.Nov ->
            11

        Time.Dec ->
            12


sanitizeFilename : String -> String -> String
sanitizeFilename initial raw =
    let
        trimmed =
            trimTrailingDots raw

        replaced =
            String.map
                (\c ->
                    if isForbiddenChar c then
                        '_'

                    else
                        c
                )
                trimmed
    in
    if String.isEmpty replaced then
        initial

    else
        replaced


trimTrailingDots : String -> String
trimTrailingDots s =
    let
        trimmed =
            String.trim s
    in
    if String.endsWith "." trimmed then
        trimTrailingDots (String.dropRight 1 trimmed)

    else
        trimmed


isForbiddenChar : Char -> Bool
isForbiddenChar c =
    let
        code =
            Char.toCode c
    in
    isControlChar c
        || List.member c [ '\\', '/', ':', '*', '?', '"', '<', '>', '|' ]
        || code == 127


isControlChar : Char -> Bool
isControlChar c =
    let
        code =
            Char.toCode c
    in
    code < 32 || (code >= 127 && code <= 159)


finalFilename : String -> String -> String
finalFilename initial raw =
    let
        base =
            sanitizeFilename initial raw
    in
    if String.endsWith ".png" (String.toLower base) then
        base

    else
        base ++ ".png"


normalizeCondition : String -> String
normalizeCondition text =
    text
        |> String.filter (\c -> not (isControlChar c))
        |> String.trim


showNoBeats : Measurement -> Bool -> Bool
showNoBeats measurement anyBeats =
    case measurement.phase of
        Ended _ ->
            not anyBeats && String.contains "F=0.0" measurement.condition

        _ ->
            False


mergeWarnings : List Warning -> List Warning -> List Warning
mergeWarnings first second =
    List.foldl
        (\w acc ->
            if List.any (\x -> x.code == w.code) acc then
                List.map
                    (\x ->
                        if x.code == w.code then
                            { x | count = x.count + w.count }

                        else
                            x
                    )
                    acc

            else
                acc ++ [ w ]
        )
        first
        second


bytesToList : Bytes.Bytes -> List Int
bytesToList bytes =
    BytesDecode.decode
        (BytesDecode.loop
            ( [], Bytes.width bytes )
            (\( acc, remaining ) ->
                if remaining > 0 then
                    BytesDecode.unsignedInt8
                        |> BytesDecode.andThen (\b -> BytesDecode.succeed (BytesDecode.Loop ( b :: acc, remaining - 1 )))

                else
                    BytesDecode.succeed (BytesDecode.Done acc)
            )
        )
        bytes
    |> Maybe.withDefault []
    |> List.reverse


chunksOf : Int -> List a -> List (List a)
chunksOf n list =
    if List.isEmpty list then
        []

    else
        List.take n list :: chunksOf n (List.drop n list)
