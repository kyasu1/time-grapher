module Measurement exposing
    ( initial
    , applyEvent
    , interrupt
    , reset
    , addWarning
    )

import Array
import Geometry
import Types exposing (Event(..), Measurement, Phase(..), Row, Warning)


initial : Measurement
initial =
    { phase = Waiting
    , rows = Array.empty
    , condition = ""
    , warnings = []
    }


reset : Measurement -> Measurement
reset _ =
    initial


addWarning : Warning -> Measurement -> Measurement
addWarning w m =
    case List.filter (\x -> x.code == w.code) m.warnings of
        [] ->
            { m | warnings = w :: m.warnings }

        _ :: rest ->
            { m | warnings = List.map (\x -> if x.code == w.code then { x | count = x.count + 1 } else x) m.warnings }


applyEvent : Event -> Measurement -> Measurement
applyEvent event m =
    case event of
        RowReceived bytes ->
            case m.phase of
                Measuring ->
                    if Array.length m.rows >= 375 then
                        addWarning { code = "too-many-rows", count = 1 } m

                    else
                        let
                            index =
                                Array.length m.rows
                        in
                        { m | rows = Array.push { index = index, path = Geometry.rowPath index bytes } m.rows }

                _ ->
                    { initial | phase = Measuring }

        TextLine _ ->
            case m.phase of
                Measuring ->
                    { m | phase = Finished }

                _ ->
                    m

        ProtocolWarning w ->
            addWarning w m


interrupt : Measurement -> Measurement
interrupt m =
    if m.phase == Measuring then
        { m | phase = Interrupted }

    else
        m
