module Protocol exposing (Parser, initial, feed, reset)

import Types exposing (Event(..), Warning)


type Parser
    = Seek { pendingGs : Bool }
    | Command { text : List Int, overflowed : Bool }
    | Gs { text : List Int, overflowed : Bool }
    | RowHeader { text : List Int, overflowed : Bool, remaining : Int, header : List Int }
    | RowData { bytes : List Int }
    | RowTrailer { remaining : Int, first : List Int }
    | Text { text : List Int, overflowed : Bool }
    | Skip { remaining : Int, next : NextState }


type NextState
    = ToCommand
    | ToText


initial : Parser
initial =
    Seek { pendingGs = False }


reset : Parser -> Parser
reset _ =
    initial


{-| 1バイトずつ処理する。受信区切りで結果が変わらない。-}
feed : Parser -> Int -> ( Parser, List Event )
feed parser byte =
    case parser of
        Seek st ->
            if byte == 29 then
                ( Seek { pendingGs = True }, [] )

            else if byte == 42 && st.pendingGs then
                ( RowHeader { text = [], overflowed = False, remaining = 2, header = [] }, [] )

            else
                ( Seek { pendingGs = False }, [] )

        Command st ->
            case byte of
                29 ->
                    ( Gs st, [] )

                18 ->
                    ( Skip { remaining = 2, next = ToCommand }, [] )

                27 ->
                    ( Skip { remaining = 1, next = ToCommand }, [] )

                10 ->
                    ( Command { text = [], overflowed = False }, [ TextLine (List.reverse st.text) ])

                _ ->
                    ( Command (appendText st byte), [] )

        Gs st ->
            case byte of
                42 ->
                    ( RowHeader { text = [], overflowed = False, remaining = 2, header = [] }, [] )

                47 ->
                    ( Skip { remaining = 3, next = ToText }, [] )

                _ ->
                    ( Command (appendText { text = [], overflowed = False } byte), [ ProtocolWarning { code = "gs-unknown", count = 1 } ] )

        RowHeader st ->
            let
                header =
                    st.header ++ [ byte ]
            in
            if List.length header == 2 then
                ( RowData { bytes = [] }
                , if header /= [ 48, 1 ] then
                    [ ProtocolWarning { code = "row-header", count = 1 } ]

                  else
                    []
                )

            else
                ( RowHeader { st | header = header }, [] )

        RowData st ->
            let
                bytes =
                    st.bytes ++ [ byte ]
            in
            if List.length bytes == 384 then
                ( RowTrailer { remaining = 3, first = [] }, [ RowReceived bytes ] )

            else
                ( RowData { bytes = bytes }, [] )

        RowTrailer st ->
            let
                first =
                    st.first ++ [ byte ]
                remaining =
                    st.remaining - 1
            in
            if remaining == 0 then
                ( Command { text = [], overflowed = False }
                , if List.take 2 first /= [ 29, 47 ] then
                    [ ProtocolWarning { code = "row-trailer", count = 1 } ]

                  else
                    []
                )

            else
                ( RowTrailer { remaining = remaining, first = first }, [] )

        Text st ->
            case byte of
                10 ->
                    ( Command { text = [], overflowed = False }, [ TextLine (List.reverse st.text) ])

                _ ->
                    ( Text (appendText st byte), [] )

        Skip st ->
            let
                remaining =
                    st.remaining - 1
            in
            if remaining == 0 then
                case st.next of
                    ToCommand ->
                        ( Command { text = [], overflowed = False }, [] )

                    ToText ->
                        ( Text { text = [], overflowed = False }, [] )

            else
                ( Skip { remaining = remaining, next = st.next }, [] )


appendText : { text : List Int, overflowed : Bool } -> Int -> { text : List Int, overflowed : Bool }
appendText st byte =
    if List.length st.text < 256 then
        { text = byte :: st.text, overflowed = st.overflowed }

    else if st.overflowed then
        st

    else
        { st | overflowed = True }
