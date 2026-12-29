module Replay exposing (split)

import Protocol
import Types exposing (Event(..))


type alias State =
    { parser : Protocol.Parser
    , currentRev : List Int
    , hasRow : Bool
    , doneRev : List (List Int)
    }


split : List Int -> List (List Int)
split bytes =
    let
        state =
            List.foldl stepByte initialState bytes
    in
    List.reverse (closeTrailing state)


initialState : State
initialState =
    { parser = Protocol.initial
    , currentRev = []
    , hasRow = False
    , doneRev = []
    }


stepByte : Int -> State -> State
stepByte byte state =
    let
        ( nextParser, events ) =
            Protocol.feed state.parser byte

        currentRev =
            byte :: state.currentRev

        hasRow =
            state.hasRow || List.any isRowReceived events
    in
    if hasRow && List.any isTextLine events then
        { parser = Protocol.initial
        , currentRev = []
        , hasRow = False
        , doneRev = List.reverse currentRev :: state.doneRev
        }

    else
        { state
            | parser = nextParser
            , currentRev = currentRev
            , hasRow = hasRow
        }


isRowReceived : Event -> Bool
isRowReceived event =
    case event of
        RowReceived _ ->
            True

        _ ->
            False


isTextLine : Event -> Bool
isTextLine event =
    case event of
        TextLine _ ->
            True

        _ ->
            False


closeTrailing : State -> List (List Int)
closeTrailing state =
    if state.hasRow then
        List.reverse state.currentRev :: state.doneRev

    else
        state.doneRev
