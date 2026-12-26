module Settings exposing (default, encode, decode, validScale)

import Json.Decode as Decode
import Json.Encode as Encode
import Types exposing (Orientation(..), PrintPosition(..), Settings)


default : Settings
default =
    { version = 1
    , orientation = Horizontal
    , scale = 1.0
    , autoScroll = True
    , showTicks = True
    , showRateLines = True
    , notifyFinish = True
    , printPosition = Center
    , autoConnect = True
    }


validScale : Float -> Bool
validScale s =
    List.member s [ 1.0, 0.7, 0.5 ]


encode : Settings -> Encode.Value
encode s =
    Encode.object
        [ ( "version", Encode.int s.version )
        , ( "orientation", Encode.string <| orientationToString s.orientation )
        , ( "scale", Encode.float s.scale )
        , ( "autoScroll", Encode.bool s.autoScroll )
        , ( "showTicks", Encode.bool s.showTicks )
        , ( "showRateLines", Encode.bool s.showRateLines )
        , ( "notifyFinish", Encode.bool s.notifyFinish )
        , ( "printPosition", Encode.string <| printPositionToString s.printPosition )
        , ( "autoConnect", Encode.bool s.autoConnect )
        ]


orientationToString : Orientation -> String
orientationToString o =
    case o of
        Horizontal ->
            "horizontal"

        Vertical ->
            "vertical"


printPositionToString : PrintPosition -> String
printPositionToString p =
    case p of
        LeftOrTop ->
            "left"

        Center ->
            "center"

        RightOrBottom ->
            "right"


decode : Decode.Decoder Settings
decode =
    Decode.map2
        (\version rest -> { rest | version = version })
        (fieldOr "version" Decode.int default.version)
        (Decode.map8
            (\orientation scale autoScroll showTicks showRateLines notifyFinish printPosition autoConnect ->
                { version = default.version
                , orientation = orientation
                , scale = scale
                , autoScroll = autoScroll
                , showTicks = showTicks
                , showRateLines = showRateLines
                , notifyFinish = notifyFinish
                , printPosition = printPosition
                , autoConnect = autoConnect
                }
            )
            (fieldOr "orientation" orientationDecoder default.orientation)
            (fieldOr "scale" Decode.float default.scale |> Decode.map validateScale)
            (fieldOr "autoScroll" Decode.bool default.autoScroll)
            (fieldOr "showTicks" Decode.bool default.showTicks)
            (fieldOr "showRateLines" Decode.bool default.showRateLines)
            (fieldOr "notifyFinish" Decode.bool default.notifyFinish)
            (fieldOr "printPosition" printPositionDecoder default.printPosition)
            (fieldOr "autoConnect" Decode.bool default.autoConnect)
        )


fieldOr : String -> Decode.Decoder a -> a -> Decode.Decoder a
fieldOr key decoder fallback =
    Decode.oneOf
        [ Decode.maybe (Decode.field key decoder)
            |> Decode.map (Maybe.withDefault fallback)
        , Decode.succeed fallback
        ]


validateScale : Float -> Float
validateScale s =
    if validScale s then
        s

    else
        default.scale


orientationDecoder : Decode.Decoder Orientation
orientationDecoder =
    Decode.string
        |> Decode.andThen
            (\s ->
                case s of
                    "vertical" ->
                        Decode.succeed Vertical

                    "horizontal" ->
                        Decode.succeed Horizontal

                    _ ->
                        Decode.fail ("unknown orientation: " ++ s)
            )


printPositionDecoder : Decode.Decoder PrintPosition
printPositionDecoder =
    Decode.string
        |> Decode.andThen
            (\s ->
                case s of
                    "left" ->
                        Decode.succeed LeftOrTop

                    "right" ->
                        Decode.succeed RightOrBottom

                    "center" ->
                        Decode.succeed Center

                    _ ->
                        Decode.fail ("unknown printPosition: " ++ s)
            )
