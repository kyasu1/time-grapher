module ConnectionChoice exposing
    ( Environment
    , usable
    , effectiveSource
    , effectiveAddress
    , parseAddress
    , Startup(..)
    , startup
    )

import Types exposing (ConnectionSource(..), Settings)


type alias Environment =
    { serialSupported : Bool
    , serverSupported : Bool
    , servedFrom : Maybe String
    }


usable : Environment -> ConnectionSource -> Bool
usable env source =
    case source of
        Usb ->
            env.serialSupported

        Server ->
            env.serverSupported


effectiveSource : Environment -> Settings -> Maybe ConnectionSource
effectiveSource env settings =
    case settings.connectionSource of
        Just source ->
            if usable env source then
                Just source

            else
                soleUsable env

        Nothing ->
            soleUsable env


soleUsable : Environment -> Maybe ConnectionSource
soleUsable env =
    case ( usable env Usb, usable env Server ) of
        ( True, True ) ->
            Nothing

        ( True, False ) ->
            Just Usb

        ( False, True ) ->
            if env.servedFrom /= Nothing then
                Just Server

            else
                Nothing

        ( False, False ) ->
            Nothing


effectiveAddress : Environment -> Settings -> String
effectiveAddress env settings =
    if String.trim settings.serverAddress /= "" then
        settings.serverAddress

    else
        Maybe.withDefault "" env.servedFrom


parseAddress : String -> Result String String
parseAddress input =
    let
        trimmed =
            String.trim input

        shapeError =
            Err "アドレスの形が正しくありません。例: timegrapher.local"
    in
    if trimmed == "" then
        Err "アドレスを入力してください。"

    else if String.startsWith "https://" trimmed then
        Err "https:// では接続できません。ホスト名だけを入力してください。"

    else
        let
            withoutScheme =
                if String.startsWith "http://" trimmed then
                    String.dropLeft 7 trimmed

                else
                    trimmed
        in
        if withoutScheme == "" then
            shapeError

        else
            let
                address =
                    if String.endsWith "/" withoutScheme then
                        String.dropRight 1 withoutScheme

                    else
                        withoutScheme
            in
            case String.split ":" address of
                host :: portText :: [] ->
                    if validHost host && validPort portText then
                        Ok address

                    else
                        shapeError

                host :: [] ->
                    if validHost host then
                        Ok address

                    else
                        shapeError

                _ ->
                    shapeError


validHost : String -> Bool
validHost host =
    if String.isEmpty host then
        False

    else if String.startsWith "." host || String.endsWith "." host then
        False

    else if String.contains ".." host then
        False

    else
        String.all hostCharOk host


hostCharOk : Char -> Bool
hostCharOk c =
    Char.isAlphaNum c || c == '.' || c == '-'


validPort : String -> Bool
validPort portText =
    if String.isEmpty portText || not (String.all Char.isDigit portText) then
        False

    else
        case String.toInt portText of
            Just n ->
                n >= 1 && n <= 65535

            Nothing ->
                False


type Startup
    = Wait
    | ConnectUsb { remember : Bool }
    | ConnectServer String


startup : Environment -> Int -> Settings -> Startup
startup env grantedPortCount settings =
    if not settings.autoConnect then
        Wait

    else
        case settings.connectionSource of
            Just Usb ->
                if env.serialSupported && grantedPortCount == 1 then
                    ConnectUsb { remember = False }

                else
                    startupUnselected env grantedPortCount settings

            Just Server ->
                if env.serverSupported then
                    let
                        address =
                            effectiveAddress env settings
                    in
                    if address == "" then
                        Wait

                    else
                        ConnectServer address

                else
                    startupUnselected env grantedPortCount settings

            Nothing ->
                startupUnselected env grantedPortCount settings


startupUnselected : Environment -> Int -> Settings -> Startup
startupUnselected env grantedPortCount settings =
    if env.serialSupported && grantedPortCount == 1 then
        ConnectUsb { remember = settings.connectionSource == Nothing }

    else
        Wait
