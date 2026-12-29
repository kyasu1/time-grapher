module Protocol exposing (Parser, initial, feed, reset)

import Types exposing (Event(..), Warning)


type Parser
    = Seek { pendingGs : Bool }
    | Command { text : List Int, overflowed : Bool }
    | Gs { text : List Int, overflowed : Bool }
    | RowHeader { remaining : Int, header : List Int }
    | RowData { remaining : Int, bytesRev : List Int }
    | RowTrailer { remaining : Int, first : List Int }
    | RowStart { bytes : List Int }
    | Text { text : List Int, overflowed : Bool }
    | Skip { remaining : Int, dest : SkipDest }


type SkipDest
    = ToCommand { text : List Int, overflowed : Bool }
    | ToText


initial : Parser
initial =
    Seek { pendingGs = False }


reset : Parser -> Parser
reset _ =
    initial


{-| 1バイトずつ処理する。受信の区切り位置で結果が変わらない。 -}
feed : Parser -> Int -> ( Parser, List Event )
feed parser byte =
    case parser of
        Seek st ->
            if byte == 29 then
                ( Seek { pendingGs = True }, [] )

            else if byte == 42 && st.pendingGs then
                ( RowHeader { remaining = 2, header = [] }, [] )

            else
                ( Seek { pendingGs = False }, [] )

        Command st ->
            case byte of
                29 ->
                    ( Gs st, [] )

                18 ->
                    ( Skip { remaining = 2, dest = ToCommand st }, [] )

                27 ->
                    ( Skip { remaining = 1, dest = ToCommand st }, [] )

                10 ->
                    ( Command { text = [], overflowed = False }, [ TextLine (List.reverse st.text) ] )

                _ ->
                    let
                        ( st2, evs ) =
                            appendText st byte
                    in
                    ( Command st2, evs )

        Gs st ->
            case byte of
                42 ->
                    ( RowHeader { remaining = 2, header = [] }, [] )

                47 ->
                    ( Skip { remaining = 3, dest = ToText }, [] )

                _ ->
                    ( Command st, [ ProtocolWarning { code = "gs-unknown", count = 1 } ] )

        RowHeader st ->
            let
                header =
                    st.header ++ [ byte ]
            in
            if st.remaining > 1 then
                ( RowHeader { remaining = st.remaining - 1, header = header }, [] )

            else if header == [ 48, 1 ] then
                ( RowData { remaining = 384, bytesRev = [] }, [] )

            else
                ( RowData { remaining = 384, bytesRev = [] }
                , [ ProtocolWarning { code = "row-header", count = 1 } ]
                )

        RowData st ->
            if st.remaining > 1 then
                ( RowData { remaining = st.remaining - 1, bytesRev = byte :: st.bytesRev }, [] )

            else
                ( RowTrailer { remaining = 3, first = [] }
                , [ RowReceived (List.reverse (byte :: st.bytesRev)) ]
                )

        RowTrailer st ->
            let
                first =
                    st.first ++ [ byte ]
            in
            if st.remaining > 1 then
                ( RowTrailer { remaining = st.remaining - 1, first = first }, [] )

            else if List.take 2 first /= [ 29, 47 ] then
                ( RowStart { bytes = [] }
                , [ ProtocolWarning { code = "row-trailer", count = 1 } ]
                )

            else
                ( RowStart { bytes = [] }, [] )

        RowStart st ->
            let
                bytes =
                    st.bytes ++ [ byte ]
            in
            if not (rowStartPrefixMatches bytes) then
                feedList (Command { text = [], overflowed = False }) bytes

            else if List.length bytes == 6 then
                ( RowData { remaining = 384, bytesRev = [] }
                , if rowStartDamaged bytes then
                    [ ProtocolWarning { code = "row-header-damaged", count = 1 } ]

                  else
                    []
                )

            else
                ( RowStart { bytes = bytes }, [] )

        Text st ->
            if byte == 10 then
                ( Command { text = [], overflowed = False }, [ TextLine (List.reverse st.text) ] )

            else
                let
                    ( st2, evs ) =
                        appendText st byte
                in
                ( Text st2, evs )

        Skip st ->
            if st.remaining > 1 then
                ( Skip { remaining = st.remaining - 1, dest = st.dest }, [] )

            else
                case st.dest of
                    ToCommand commandState ->
                        ( Command commandState, [] )

                    ToText ->
                        ( Text { text = [], overflowed = False }, [] )


feedList : Parser -> List Int -> ( Parser, List Event )
feedList parser bytes =
    case bytes of
        [] ->
            ( parser, [] )

        byte :: rest ->
            let
                ( next, events ) =
                    feed parser byte

                ( final, restEvents ) =
                    feedList next rest
            in
            ( final, events ++ restEvents )


rowStartPrefixMatches : List Int -> Bool
rowStartPrefixMatches bytes =
    List.indexedMap
        (\index byte ->
            case index of
                1 ->
                    byte == 0x40

                3 ->
                    byte == 0x2A

                4 ->
                    byte == 0x30

                5 ->
                    byte == 0x01

                _ ->
                    True
        )
        bytes
        |> List.all identity


rowStartDamaged : List Int -> Bool
rowStartDamaged bytes =
    case bytes of
        b1 :: _ :: b3 :: _ ->
            b1 /= 0x1B || b3 /= 0x1D

        _ ->
            False


appendText :
    { text : List Int, overflowed : Bool }
    -> Int
    -> ( { text : List Int, overflowed : Bool }, List Event )
appendText st byte =
    if List.length st.text < 256 then
        ( { st | text = byte :: st.text }, [] )

    else if st.overflowed then
        ( st, [] )

    else
        ( { st | overflowed = True }
        , [ ProtocolWarning { code = "text-overflow", count = 1 } ]
        )
