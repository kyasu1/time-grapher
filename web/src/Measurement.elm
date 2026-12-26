module Measurement exposing
    ( initial
    , arm
    , disarm
    , reset
    , applyEvent
    , finish
    , addWarning
    , addWarningOnce
    , checkTimeout
    , isStale
    , rowHasBeats
    )

import Array
import Geometry
import GridPreview
import Time
import Types exposing (EndReason(..), Event(..), Measurement, Phase(..), Row, Warning)


maxRows : Int
maxRows =
    375


initial : Measurement
initial =
    { phase = Idle
    , rows = Array.empty
    , condition = ""
    , warnings = []
    }


arm : Measurement -> Measurement
arm m =
    { m | phase = Armed }


disarm : Measurement -> Measurement
disarm m =
    case m.phase of
        Armed ->
            { m | phase = Idle }

        _ ->
            m


reset : Measurement -> Measurement
reset _ =
    initial


applyEvent : Event -> Measurement -> Measurement
applyEvent event m =
    case event of
        RowReceived bytes ->
            case m.phase of
                Armed ->
                    let
                        index =
                            0
                    in
                    { phase = Measuring
                    , rows =
                        Array.fromList
                            [ { index = index
                              , path = Geometry.rowPath index bytes
                              , separator = GridPreview.detectSeparatorRow bytes
                              }
                            ]
                    , condition = ""
                    , warnings = []
                    }

                Measuring ->
                    if Array.length m.rows >= maxRows then
                        addWarningOnce { code = "too-many-rows", count = 1 } m

                    else
                        let
                            index =
                                Array.length m.rows
                        in
                        { m
                            | rows =
                                Array.push
                                    { index = index
                                    , path = Geometry.rowPath index bytes
                                    , separator = GridPreview.detectSeparatorRow bytes
                                    }
                                    m.rows
                        }

                _ ->
                    m

        TextLine _ ->
            case m.phase of
                Measuring ->
                    { m
                        | phase =
                            Ended
                                (if Array.length m.rows == maxRows then
                                    Completed

                                 else
                                    StoppedEarly
                                )
                    }

                _ ->
                    m

        ProtocolWarning w ->
            addWarning w m


finish : EndReason -> Measurement -> Measurement
finish reason m =
    case m.phase of
        Measuring ->
            { m | phase = Ended reason }

        _ ->
            m


addWarning : Warning -> Measurement -> Measurement
addWarning w m =
    if List.any (\x -> x.code == w.code) m.warnings then
        { m
            | warnings =
                List.map
                    (\x ->
                        if x.code == w.code then
                            { x | count = x.count + w.count }

                        else
                            x
                    )
                    m.warnings
        }

    else
        { m | warnings = w :: m.warnings }


addWarningOnce : Warning -> Measurement -> Measurement
addWarningOnce w m =
    if List.any (\x -> x.code == w.code) m.warnings then
        m

    else
        { m | warnings = w :: m.warnings }


checkTimeout : Time.Posix -> Maybe Time.Posix -> Measurement -> Measurement
checkTimeout now startTime m =
    if m.phase == Measuring then
        case startTime of
            Just start ->
                if Time.posixToMillis now - Time.posixToMillis start >= 660000 then
                    finish TimedOut m

                else
                    m

            Nothing ->
                m

    else
        m


isStale : Time.Posix -> Maybe Time.Posix -> Bool
isStale now lastDataTime =
    case lastDataTime of
        Just last ->
            Time.posixToMillis now - Time.posixToMillis last >= 10000

        Nothing ->
            False


{-| 枠線・中心線・約20秒ごとの横線だけの行は打点なしとみなす。 -}
rowHasBeats : List Int -> Bool
rowHasBeats bytes =
    let
        indexed =
            List.indexedMap (\i b -> ( i, b )) bytes

        columnsFor bit =
            List.filterMap
                (\( col, byte ) ->
                    if Geometry.bitSet byte bit && not (isFrameColumn col) then
                        Just col

                    else
                        Nothing
                )
                indexed

        hasBeat bit =
            let
                cols =
                    columnsFor bit
            in
            if List.isEmpty cols then
                False

            else
                not (isGuideLine cols)
    in
    List.any hasBeat (List.range 0 7)


isFrameColumn : Int -> Bool
isFrameColumn col =
    col == 0 || col == 383 || (col >= 190 && col <= 194)


isGuideLine : List Int -> Bool
isGuideLine cols =
    List.length cols >= 2
        && List.all (\c -> c >= 12 && c <= 372 && modBy 4 c == 0) cols
