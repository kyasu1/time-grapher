module Main exposing (main)

import Array
import Bytes
import Bytes.Decode as BytesDecode
import Json.Decode
import Browser
import Browser.Navigation as Nav
import Url
import File
import Geometry
import Html
import Measurement
import Msg exposing (DragState(..), Msg(..), SaveDialog)
import Ports exposing (FromJs(..), Flags)
import Protocol
import Settings
import Task
import Time
import Types exposing (Connection(..), Event(..), Measurement, Orientation(..), Phase(..), Point, PrintPosition(..), RateLine, Settings)
import View


type alias Model =
    { title : String
    , connection : Connection
    , measurement : Measurement
    , settings : Settings
    , parser : Protocol.Parser
    , rateLines : List RateLine
    , nextRateLineId : Int
    , nextMeasurementId : Int
    , currentMeasurementId : Int
    , lastBeatTime : Maybe Time.Posix
    , stale : Bool
    , dragState : DragState
    , saveDialog : Maybe SaveDialog
    , captureBytes : Int
    , captureFull : Bool
    , notice : Maybe String
    , playing : Bool
    , playbackQueue : List (List Int)
    , serialSupported : Bool
    , errors : List String
    }


main : Program Json.Decode.Value Model Msg
main =
    Browser.application
        { init = \flags _ _ -> init flags
        , update = update
        , subscriptions = subscriptions
        , onUrlChange = \_ -> NoOp
        , onUrlRequest = \_ -> NoOp
        , view = \m -> { title = "Time Grapher", body = [ View.view (viewModel m) ] }
        }


viewModel : Model -> View.ViewModel
viewModel m =
    { title = m.title
    , connection = m.connection
    , measurement = m.measurement
    , settings = m.settings
    , rateLines = m.rateLines
    , saveDialog = m.saveDialog
    , captureBytes = m.captureBytes
    , captureFull = m.captureFull
    , notice = m.notice
    , stale = m.stale
    , playing = m.playing
    , serialSupported = m.serialSupported
    , errors = m.errors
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
                    }

        settings =
            Maybe.withDefault Settings.default flags.settings

        model =
            { title = ""
            , connection =
                if flags.serialSupported then
                    Disconnected

                else
                    Unsupported
            , measurement = Measurement.initial
            , settings = settings
            , parser = Protocol.initial
            , rateLines = []
            , nextRateLineId = 1
            , nextMeasurementId = 1
            , currentMeasurementId = 0
            , lastBeatTime = Nothing
            , stale = False
            , dragState = NotDragging
            , saveDialog = Nothing
            , captureBytes = 0
            , captureFull = False
            , notice = Nothing
            , playing = False
            , playbackQueue = []
            , serialSupported = flags.serialSupported
            , errors = []
            }
    in
    if flags.serialSupported && flags.grantedPortCount == 1 && settings.autoConnect then
        ( model, Ports.toJs (Ports.encodeConnect "granted") )

    else
        ( model, Cmd.none )


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Ports.fromJs ((Json.Decode.decodeValue Ports.decodeFromJs >> Result.withDefault (Ports.ConnectionState "disconnected" Nothing) >> FromJs))
        , Time.every 1000 Tick
        , if model.playing then
            Time.every 50 PlaybackTick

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
            ( { model | connection = Connecting }, Ports.toJs (Ports.encodeConnect "request") )

        DisconnectPressed ->
            ( { model | connection = Disconnecting }, Ports.toJs Ports.encodeDisconnect )

        ResetPressed ->
            ( { model
                | measurement = Measurement.initial
                , parser = Protocol.reset model.parser
                , rateLines = []
                , dragState = NotDragging
                , lastBeatTime = Nothing
                , stale = False
              }
            , Cmd.none
            )

        TitleChanged t ->
            ( { model | title = t }, Ports.toJs (Ports.encodeSetDocumentTitle t) )

        SetOrientation o ->
            let
                s =
                    model.settings

                settings =
                    { s | orientation = o }
            in
            ( { model | settings = settings }, Ports.toJs (Ports.encodeSaveSettings settings) )

        SetScale s ->
            let
                s2 =
                    model.settings

                settings =
                    { s2 | scale = s }
            in
            ( { model | settings = settings }, Ports.toJs (Ports.encodeSaveSettings settings) )

        ToggleAutoScroll ->
            saveSetting model (\s -> { s | autoScroll = not s.autoScroll })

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
            ( { model | saveDialog = Just (SaveDialog (initialFilename model) "") }
            , Cmd.none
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
                    ( { model | saveDialog = Nothing }
                    , Ports.toJs (Ports.encodeExportPng "download" (Just d.filename))
                    )

                Nothing ->
                    ( model, Cmd.none )

        CopyPressed ->
            ( model, Ports.toJs (Ports.encodeExportPng "copy" Nothing) )

        PrintPressed ->
            ( model, Ports.toJs Ports.encodePrint )

        SaveCapturePressed ->
            ( model, Ports.toJs Ports.encodeSaveCapture )

        ClearCapturePressed ->
            ( model, Ports.toJs Ports.encodeClearCapture )

        CaptureFileSelected files ->
            case Array.toList files of
                file :: _ ->
                    if File.size file > 4194304 then
                        ( { model | errors = "file-invalid" :: List.filter ((/=) "file-invalid") model.errors }, Cmd.none )

                    else
                        ( model, Task.perform FileLoaded (File.toBytes file) )

                [] ->
                    ( model, Cmd.none )

        FileLoaded bytes ->
            let
                chunks =
                    bytesToList bytes |> chunksOf 3900
            in
            ( { model
                | measurement = Measurement.initial
                , parser = Protocol.reset model.parser
                , playbackQueue = chunks
                , playing = True
              }
            , Cmd.none
            )

        BeatTime now ->
            ( { model | lastBeatTime = Just now }, Cmd.none )

        PlaybackTick _ ->
            playbackTick model

        Tick now ->
            let
                stale =
                    case model.lastBeatTime of
                        Just last ->
                            model.connection == Connected
                                && model.measurement.phase == Measuring
                                && Time.posixToMillis now - Time.posixToMillis last > 30000

                        Nothing ->
                            False
            in
            ( { model | stale = stale }, Cmd.none )

        DeleteRateLine id ->
            ( { model | rateLines = List.filter (\l -> l.id /= id) model.rateLines }, Cmd.none )

        DeleteAllRateLines ->
            ( { model | rateLines = [] }, Cmd.none )

        PointerDown x y ->
            pointerDown x y model

        PointerMove x y ->
            pointerMove x y model

        PointerUp ->
            ( { model | dragState = NotDragging }, Cmd.none )

        RateLineKey _ _ _ ->
            ( model, Cmd.none )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )

        ShowSaveDialog ->
            ( { model | saveDialog = Just (SaveDialog (initialFilename model) "") }, Cmd.none )


saveSetting : Model -> (Settings -> Settings) -> ( Model, Cmd Msg )
saveSetting model f =
    let
        settings =
            f model.settings
    in
    ( { model | settings = settings }, Ports.toJs (Ports.encodeSaveSettings settings) )


initialFilename : Model -> String
initialFilename model =
    if String.isEmpty model.title then
        "time-grapher"

    else
        String.replace "/" "-" model.title


handleFromJs : FromJs -> Model -> ( Model, Cmd Msg )
handleFromJs fromJs model =
    case fromJs of
        ConnectionState state reason ->
            case state of
                "connected" ->
                    ( { model | connection = Connected, errors = removeError "port-open-failed" model.errors }, Cmd.none )

                "disconnected" ->
                    let
                        m =
                            { model | connection = Disconnected, playing = False }
                    in
                    ( { m | measurement = Measurement.interrupt m.measurement }, Cmd.none )

                "connecting" ->
                    ( { model | connection = Connecting }, Cmd.none )

                "disconnecting" ->
                    ( { model | connection = Disconnecting }, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        Bytes bytes ->
            let
                ( m2, c2 ) = feedBytes model bytes
            in
            ( m2, Cmd.batch [ c2, Task.perform BeatTime Time.now ] )

        SerialWarning code ->
            ( { model | measurement = Measurement.addWarning { code = code, count = 1 } model.measurement }, Cmd.none )

        TextDecoded id text ->
            if id == model.currentMeasurementId then
                let
                    m2 =
                        model.measurement

                    m3 =
                        { m2 | condition = text }
                in
                ( { model | measurement = m3 }, Cmd.none )

            else
                ( model, Cmd.none )

        CaptureSize bytes full ->
            ( { model | captureBytes = bytes, captureFull = full }, Cmd.none )

        ExportDone action ->
            ( { model | notice = Just (if action == "copy" then "コピーしました" else "ダウンロードしました") }, Cmd.none )

        ErrorCode code ->
            ( { model | errors = code :: List.filter ((/=) code) model.errors }, Cmd.none )

        Shortcut action ->
            handleShortcut action model


removeError : String -> List String -> List String
removeError code errors =
    List.filter ((/=) code) errors


feedBytes : Model -> List Int -> ( Model, Cmd Msg )
feedBytes model bytes =
    let
        initial =
            { parser = model.parser
            , events = []
            , measurement = model.measurement
            , nextId = model.nextMeasurementId
            , currentId = model.currentMeasurementId
            , cmds = []
            }

        step byte acc =
            let
                ( p2, evts ) =
                    Protocol.feed acc.parser byte

                acc2 =
                    { acc | parser = p2 }
            in
            List.foldl
                (\ev a ->
                    case ev of
                        RowReceived _ ->
                            let
                                m2 =
                                    Measurement.applyEvent ev a.measurement
                            in
                            if a.measurement.phase == Waiting && m2.phase == Measuring then
                                { a
                                | events = ev :: a.events
                                , measurement = m2
                                , nextId = a.nextId + 1
                                , currentId = a.nextId
                                , cmds = Ports.encodeDecodeText a.nextId [] :: a.cmds
                                }

                            else
                                { a | events = ev :: a.events, measurement = m2 }

                        TextLine textBytes ->
                            let
                                m2 =
                                    Measurement.applyEvent ev a.measurement
                            in
                            if a.measurement.phase == Measuring && m2.phase == Finished then
                                { a
                                | events = ev :: a.events
                                , measurement = m2
                                , cmds = Ports.encodeDecodeText a.currentId textBytes :: a.cmds
                                }

                            else
                                { a | events = ev :: a.events, measurement = m2 }

                        ProtocolWarning _ ->
                            { a | events = ev :: a.events, measurement = Measurement.applyEvent ev a.measurement }
                )
                acc2
                evts

        result =
            List.foldl step initial bytes
    in
    ( { model
        | parser = result.parser
        , measurement = result.measurement
        , nextMeasurementId = result.nextId
        , currentMeasurementId = result.currentId
      }
    , Cmd.batch (List.map Ports.toJs (List.reverse result.cmds))
    )


handleShortcut : String -> Model -> ( Model, Cmd Msg )
handleShortcut action model =
    case action of
        "connect" ->
            ( { model | connection = Connecting }, Ports.toJs (Ports.encodeConnect "request") )

        "disconnect" ->
            ( { model | connection = Disconnecting }, Ports.toJs Ports.encodeDisconnect )

        "reset" ->
            ( { model
                | measurement = Measurement.initial
                , parser = Protocol.reset model.parser
                , rateLines = []
                , dragState = NotDragging
                , lastBeatTime = Nothing
                , stale = False
              }
            , Cmd.none
            )

        "save" ->
            ( { model | saveDialog = Just (SaveDialog (initialFilename model) "") }, Cmd.none )

        "copy" ->
            ( model, Ports.toJs (Ports.encodeExportPng "copy" Nothing) )

        "print" ->
            ( model, Ports.toJs Ports.encodePrint )

        "delete-last" ->
            case model.rateLines of
                _ :: rest ->
                    ( { model | rateLines = List.reverse rest }, Cmd.none )

                [] ->
                    ( model, Cmd.none )

        _ ->
            ( model, Cmd.none )


playbackTick : Model -> ( Model, Cmd Msg )
playbackTick model =
    case model.playbackQueue of
        [] ->
            ( { model | playing = False }, Cmd.none )

        chunk :: rest ->
            let
                ( m2, _ ) =
                    feedBytes model chunk
            in
            ( { m2 | playbackQueue = rest, playing = List.isEmpty rest |> not }, Cmd.none )


pointerDown : Float -> Float -> Model -> ( Model, Cmd Msg )
pointerDown x y model =
    let
        p =
            Geometry.clampPoint (Geometry.fromScreen model.settings.orientation model.settings.scale x y)
    in
    case nearestHandle model p of
        Just handle ->
            ( { model | dragState = MovingHandle handle }
            , Cmd.none
            )

        Nothing ->
            ( { model | dragState = Creating { start = p } }, Cmd.none )


nearestHandle : Model -> Point -> Maybe { id : Int, isStart : Bool, offsetBeat : Float, offsetColumn : Float }
nearestHandle model p =
    model.rateLines
        |> List.map
            (\line ->
                let
                    ( sx, sy ) =
                        Geometry.toScreen model.settings.orientation model.settings.scale line.start

                    ( ex, ey ) =
                        Geometry.toScreen model.settings.orientation model.settings.scale line.end

                    ( px, py ) =
                        Geometry.toScreen model.settings.orientation model.settings.scale p
                in
                ( line, dist px py sx sy, dist px py ex ey )
            )
        |> List.concatMap
            (\( line, ds, de ) ->
                if ds <= de && ds < 12 then
                    [ { id = line.id, isStart = True, offsetBeat = line.start.beat - p.beat, offsetColumn = line.start.column - p.column } ]

                else if de < 12 then
                    [ { id = line.id, isStart = False, offsetBeat = line.end.beat - p.beat, offsetColumn = line.end.column - p.column } ]

                else
                    []
            )
        |> List.head


dist : Float -> Float -> Float -> Float -> Float
dist x1 y1 x2 y2 =
    sqrt ((x1 - x2) ^ 2 + (y1 - y2) ^ 2)


pointerMove : Float -> Float -> Model -> ( Model, Cmd Msg )
pointerMove x y model =
    let
        p =
            Geometry.clampPoint (Geometry.fromScreen model.settings.orientation model.settings.scale x y)
    in
    case model.dragState of
        Creating { start } ->
            ( model, Cmd.none )

        MovingHandle st ->
            let
                newPoint =
                    { beat = clamp 0 Geometry.maxBeat (p.beat + st.offsetBeat)
                    , column = clamp 0 Geometry.maxColumn (p.column + st.offsetColumn)
                    }
            in
            ( { model
                | rateLines =
                    List.map
                        (\line ->
                            if line.id == st.id then
                                if st.isStart then
                                    { line | start = newPoint }

                                else
                                    { line | end = newPoint }

                            else
                                line
                        )
                        model.rateLines
              }
            , Cmd.none
            )

        NotDragging ->
            ( model, Cmd.none )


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
