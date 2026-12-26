port module Ports exposing
    ( Flags
    , toJs
    , fromJs
    , encodeConnect
    , encodeDisconnect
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
import Types exposing (Settings)


type alias Flags =
    { serialSupported : Bool
    , grantedPortCount : Int
    , settings : Maybe Settings
    }


port toJs : Encode.Value -> Cmd msg


port fromJs : (Decode.Value -> msg) -> Sub msg


encodeConnect : String -> Encode.Value
encodeConnect mode =
    Encode.object [ ( "tag", Encode.string "connect" ), ( "mode", Encode.string mode ) ]


encodeDisconnect : Encode.Value
encodeDisconnect =
    Encode.object [ ( "tag", Encode.string "disconnect" ) ]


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
    Decode.map3 Flags
        (fieldOr "serialSupported" Decode.bool False)
        (fieldOr "grantedPortCount" Decode.int 0)
        (fieldOr "settings" (Decode.nullable Settings.decode) Nothing)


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
                        Decode.map Bytes (Decode.field "bytes" (Decode.list Decode.int))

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
