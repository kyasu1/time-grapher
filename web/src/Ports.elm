port module Ports exposing
    ( Flags
    , toJs
    , fromJs
    , encodeConnect
    , encodeDisconnect
    , encodeRecover
    , encodeDecodeText
    , encodeSaveSettings
    , encodeExportPng
    , encodePrint
    , encodeSaveCapture
    , encodeClearCapture
    , encodeSetDocumentTitle
    , decodeFlags
    , decodeFromJs
    , FromJs(..)
    )

import Json.Decode as Decode
import Json.Encode as Encode
import Settings
import Types exposing (ConnectionSource(..), Settings)


type alias Flags =
    { serialSupported : Bool
    , grantedPortCount : Int
    , settings : Maybe Settings
    , serverSupported : Bool
    , servedFrom : Maybe String
    , copySupported : Bool
    }


port toJs : Encode.Value -> Cmd msg


port fromJs : (Decode.Value -> msg) -> Sub msg


encodeConnect : { mode : String, source : ConnectionSource, address : Maybe String } -> Encode.Value
encodeConnect options =
    Encode.object
        [ ( "tag", Encode.string "connect" )
        , ( "mode", Encode.string options.mode )
        , ( "source", Encode.string (connectionSourceToString options.source) )
        , ( "address", Maybe.withDefault Encode.null (Maybe.map Encode.string options.address) )
        ]


connectionSourceToString : ConnectionSource -> String
connectionSourceToString source =
    case source of
        Usb ->
            "usb"

        Server ->
            "server"


encodeDisconnect : Encode.Value
encodeDisconnect =
    Encode.object [ ( "tag", Encode.string "disconnect" ) ]


encodeRecover : Encode.Value
encodeRecover =
    Encode.object [ ( "tag", Encode.string "recover" ) ]


encodeDecodeText : Int -> List Int -> Encode.Value
encodeDecodeText measurementId bytes =
    Encode.object
        [ ( "tag", Encode.string "decodeText" )
        , ( "measurementId", Encode.int measurementId )
        , ( "bytes", Encode.list Encode.int bytes )
        ]


encodeSaveSettings : Settings -> Encode.Value
encodeSaveSettings settings =
    Encode.object [ ( "tag", Encode.string "saveSettings" ), ( "settings", Settings.encode settings ) ]


encodeExportPng : String -> Maybe String -> Encode.Value
encodeExportPng action filename =
    Encode.object
        [ ( "tag", Encode.string "exportPng" )
        , ( "action", Encode.string action )
        , ( "filename", Maybe.withDefault Encode.null (Maybe.map Encode.string filename) )
        ]


encodePrint : Encode.Value
encodePrint =
    Encode.object [ ( "tag", Encode.string "print" ) ]


encodeSaveCapture : Encode.Value
encodeSaveCapture =
    Encode.object [ ( "tag", Encode.string "saveCapture" ) ]


encodeClearCapture : Encode.Value
encodeClearCapture =
    Encode.object [ ( "tag", Encode.string "clearCapture" ) ]


encodeSetDocumentTitle : String -> Encode.Value
encodeSetDocumentTitle title =
    Encode.object [ ( "tag", Encode.string "setDocumentTitle" ), ( "title", Encode.string title ) ]


decodeFlags : Decode.Decoder Flags
decodeFlags =
    Decode.map6 Flags
        (fieldOr "serialSupported" Decode.bool False)
        (fieldOr "grantedPortCount" Decode.int 0)
        (fieldOr "settings" (Decode.nullable Settings.decode) Nothing)
        (fieldOr "serverSupported" Decode.bool False)
        (fieldOr "servedFrom" (Decode.nullable Decode.string) Nothing)
        (fieldOr "copySupported" Decode.bool True)


fieldOr : String -> Decode.Decoder a -> a -> Decode.Decoder a
fieldOr key decoder fallback =
    Decode.oneOf
        [ Decode.maybe (Decode.field key decoder)
            |> Decode.map (Maybe.withDefault fallback)
        , Decode.succeed fallback
        ]


type FromJs
    = ConnectionState String (Maybe String)
    | Bytes (List Int)
    | TimedBytes Int (List Int)
    | Clock Int (Maybe Int)
    | SerialWarning String
    | TextDecoded Int String
    | CaptureSize Int Bool
    | ExportDone String
    | ErrorCode String
    | Shortcut String


decodeFromJs : Decode.Decoder FromJs
decodeFromJs =
    Decode.field "tag" Decode.string
        |> Decode.andThen
            (\tag ->
                case tag of
                    "connection" ->
                        Decode.map2 ConnectionState
                            (Decode.field "state" Decode.string)
                            (Decode.oneOf
                                [ Decode.field "reason" (Decode.nullable Decode.string)
                                , Decode.succeed Nothing
                                ]
                            )

                    "bytes" ->
                        let
                            bytesDecoder =
                                Decode.field "bytes" (Decode.list Decode.int)
                        in
                        Decode.oneOf
                            [ Decode.map2 TimedBytes
                                (Decode.field "at" Decode.int)
                                bytesDecoder
                            , Decode.map Bytes bytesDecoder
                            ]

                    "clock" ->
                        Decode.map2 Clock
                            (Decode.field "now" Decode.int)
                            decodeLastMeasurement

                    "serialWarning" ->
                        Decode.map SerialWarning (Decode.field "code" Decode.string)

                    "textDecoded" ->
                        Decode.map2 TextDecoded
                            (Decode.field "measurementId" Decode.int)
                            (Decode.field "text" Decode.string)

                    "captureSize" ->
                        Decode.map2 CaptureSize
                            (Decode.field "bytes" Decode.int)
                            (Decode.field "full" Decode.bool)

                    "exportDone" ->
                        Decode.map ExportDone (Decode.field "action" Decode.string)

                    "error" ->
                        Decode.map ErrorCode (Decode.field "code" Decode.string)

                    "shortcut" ->
                        Decode.map Shortcut (Decode.field "action" Decode.string)

                    _ ->
                        Decode.fail ("unknown tag: " ++ tag)
            )


decodeLastMeasurement : Decode.Decoder (Maybe Int)
decodeLastMeasurement =
    Decode.oneOf
        [ Decode.field "lastMeasurement" Decode.int
            |> Decode.map
                (\n ->
                    if n >= 0 then
                        Just n

                    else
                        Nothing
                )
        , Decode.succeed Nothing
        ]
