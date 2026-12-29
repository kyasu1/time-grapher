module RateLine exposing
    ( create
    , nearestHandle
    , updateHandle
    , moveByKey
    , label
    , Handle
    )

import Geometry
import Types exposing (Orientation(..), Point, RateLine)


type alias Handle =
    { id : Int
    , isStart : Bool
    , offsetBeat : Float
    , offsetColumn : Float
    }


create : Int -> Orientation -> Float -> Float -> Point -> Point -> Maybe RateLine
create id orientation scale beats start end =
    let
        s =
            Geometry.clampPoint beats start

        e =
            Geometry.clampPoint beats end

        ( sx, sy ) =
            Geometry.toScreen orientation scale s

        ( ex, ey ) =
            Geometry.toScreen orientation scale e
    in
    if dist sx sy ex ey < 5 then
        Nothing

    else
        Just { id = id, start = s, end = e }


nearestHandle : Orientation -> Float -> Float -> Float -> Float -> List RateLine -> Maybe Handle
nearestHandle orientation scale beats screenX screenY lines =
    let
        pointer =
            Geometry.fromScreen orientation scale beats screenX screenY

        candidate line isStart handlePoint handleX handleY =
            let
                d =
                    dist screenX screenY handleX handleY
            in
            if d <= 12 then
                Just
                    ( { dist = d
                      , handle =
                            { id = line.id
                            , isStart = isStart
                            , offsetBeat = handlePoint.beat - pointer.beat
                            , offsetColumn = handlePoint.column - pointer.column
                            }
                      }
                    )

            else
                Nothing

        candidates =
            List.filterMap
                (\line ->
                    let
                        ( sx, sy ) =
                            Geometry.toScreen orientation scale line.start

                        ( ex, ey ) =
                            Geometry.toScreen orientation scale line.end
                    in
                    case ( candidate line True line.start sx sy, candidate line False line.end ex ey ) of
                        ( Just a, Just b ) ->
                            if a.dist <= b.dist then
                                Just a

                            else
                                Just b

                        ( Just a, Nothing ) ->
                            Just a

                        ( Nothing, Just b ) ->
                            Just b

                        ( Nothing, Nothing ) ->
                            Nothing
                )
                lines

        pickBest next current =
            case current of
                Nothing ->
                    Just next

                Just best ->
                    if next.dist < best.dist then
                        Just next

                    else
                        Just best
    in
    List.foldl pickBest Nothing candidates
        |> Maybe.map .handle


updateHandle : Float -> Int -> Bool -> Point -> List RateLine -> List RateLine
updateHandle beats id isStart newPoint lines =
    let
        p =
            Geometry.clampPoint beats newPoint
    in
    List.map
        (\line ->
            if line.id == id then
                if isStart then
                    { line | start = p }

                else
                    { line | end = p }

            else
                line
        )
        lines


moveByKey : Orientation -> Float -> String -> Bool -> Point -> Point
moveByKey orientation beats key shift point =
    let
        step =
            if shift then
                10

            else
                1

        delta =
            case ( orientation, key ) of
                ( Vertical, "ArrowRight" ) ->
                    ( 0, -step )

                ( Vertical, "ArrowLeft" ) ->
                    ( 0, step )

                ( Vertical, "ArrowDown" ) ->
                    ( step, 0 )

                ( Vertical, "ArrowUp" ) ->
                    ( -step, 0 )

                ( Horizontal, "ArrowRight" ) ->
                    ( step, 0 )

                ( Horizontal, "ArrowLeft" ) ->
                    ( -step, 0 )

                ( Horizontal, "ArrowDown" ) ->
                    ( 0, step )

                ( Horizontal, "ArrowUp" ) ->
                    ( 0, -step )

                _ ->
                    ( 0, 0 )
    in
    Geometry.clampPoint beats
        { beat = point.beat + Tuple.first delta
        , column = point.column + Tuple.second delta
        }


label : RateLine -> String
label line =
    Geometry.formatRate line.start line.end


dist : Float -> Float -> Float -> Float -> Float
dist x1 y1 x2 y2 =
    sqrt ((x1 - x2) ^ 2 + (y1 - y2) ^ 2)
