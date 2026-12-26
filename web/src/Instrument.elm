module Instrument exposing (needleAngle, hasNeedle, valueText, screenReaderText)

import Geometry
import RateLine
import Types exposing (RateLine)


minRate : Float
minRate =
    -60


maxRate : Float
maxRate =
    60


needleAngle : Maybe RateLine -> Maybe Float
needleAngle maybeLine =
    case maybeLine of
        Nothing ->
            Nothing

        Just line ->
            if RateLine.label line == "—" then
                Nothing

            else
                let
                    rate =
                        Geometry.rate line.start line.end
                in
                Just (clamp minRate maxRate rate * 2)


hasNeedle : Maybe RateLine -> Bool
hasNeedle maybeLine =
    needleAngle maybeLine /= Nothing


valueText : Maybe RateLine -> String
valueText maybeLine =
    case maybeLine of
        Nothing ->
            "線を引くと表示"

        Just line ->
            String.replace " 秒/日" "" (RateLine.label line)


screenReaderText : Maybe RateLine -> String
screenReaderText maybeLine =
    case maybeLine of
        Nothing ->
            "測定線を引くと日差を表示します"

        Just line ->
            if RateLine.label line == "—" then
                "日差は測定できません"

            else
                "日差は " ++ RateLine.label line ++ " です"
