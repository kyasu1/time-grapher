module SevenBeat exposing (Dot, Placed, extractDots, place, convert)

import Array exposing (Array)
import Bitwise
import Dict exposing (Dict)
import Geometry
import Measurement
import Types exposing (Row)


type alias Dot =
    { slot : Int
    , column : Float
    }


type alias Placed =
    { beat : Int
    , offset : Float
    , onLine : Bool
    }


extractDots : Array Row -> List Dot
extractDots rows =
    Array.toIndexedList rows
        |> List.concatMap
            (\( i, row ) ->
                List.indexedMap
                    (\bit cols -> ( i * 8 + bit, cols ))
                    (List.map (columnsAtBit row.bytes) (List.range 0 7))
            )
        |> List.filterMap
            (\( slot, cols ) -> frameDot slot cols)


columnsAtBit : List Int -> Int -> List Int
columnsAtBit bytes bit =
    List.indexedMap
        (\col byte ->
            if Geometry.bitSet byte bit then
                Just col

            else
                Nothing
        )
        bytes
        |> List.filterMap identity


frameDot : Int -> List Int -> Maybe Dot
frameDot slot cols =
    let
        withoutFrame =
            List.filter
                (\col ->
                    col /= 0
                        && col /= 383
                        && not (modBy 4 slot == 0 && col == 192)
                )
                cols

        filtered =
            if List.length withoutFrame > 60 then
                List.filter (\col -> modBy 4 (col - 12) /= 0) withoutFrame

            else
                withoutFrame
    in
    case filtered of
        [] ->
            Nothing

        start :: rest ->
            let
                width =
                    firstRunWidth start rest
            in
            Just
                { slot = slot
                , column = toFloat start + toFloat (width - 1) / 2 - 12
                }


firstRunWidth : Int -> List Int -> Int
firstRunWidth start rest =
    let
        step col ( prev, width, done ) =
            if done then
                ( prev, width, True )

            else if col == prev + 1 then
                ( col, width + 1, False )

            else
                ( prev, width, True )
    in
    List.foldl step ( start, 1, False ) rest
        |> (\( _, width, _ ) -> width)


st : Float
st =
    720 * 8 / 7


wrap : Float -> Float
wrap e =
    e - 360 * toFloat (floor ((e + 180) / 360))


beatFor : Float -> Float -> Dot -> ( Int, Int, Float )
beatFor t ph dot =
    let
        k0 =
            floor ((toFloat dot.slot * 720 + ph - t) / st)

        residual k =
            wrap (dot.column - t - toFloat k * st)

        pick k ( bestK, bestAbs ) =
            let
                a =
                    abs (residual k)
            in
            if a < bestAbs then
                ( k, a )

            else
                ( bestK, bestAbs )

        ( chosenK, _ ) =
            List.foldl pick ( k0, abs (residual k0) ) [ k0 - 1, k0 + 1 ]
    in
    ( k0, chosenK, residual chosenK )


searchScore : Float -> Float -> List Dot -> Float
searchScore ph t0 dots =
    let
        step dot ( t, sumScore ) =
            let
                ( k0, k, e ) =
                    beatFor t ph dot

                penalty =
                    if k /= k0 then
                        3

                    else
                        0

                score =
                    min (abs e) 30 + penalty

                t2 =
                    if abs e < 30 then
                        t + 0.1 * e

                    else
                        t
            in
            ( t2, sumScore + score )

        ( _, total ) =
            List.foldl step ( t0, 0 ) dots
    in
    total / toFloat (List.length dots)


chunkDots : List Dot -> List ( Int, List Dot )
chunkDots dots =
    let
        total =
            List.length dots

        go start remaining acc =
            if List.isEmpty remaining then
                List.reverse acc

            else if total < 300 then
                List.reverse (( start, remaining ) :: acc)

            else if List.length remaining < 300 then
                List.reverse acc

            else
                go (start + 300)
                    (List.drop 300 remaining)
                    (( start, List.take 300 remaining ) :: acc)
    in
    go 0 dots []


phs : List Float
phs =
    List.map (\i -> toFloat (i * 103)) (List.range 0 7)


ts : List Float
ts =
    List.map (\i -> toFloat (i * 12)) (List.range 0 29)


type alias Start =
    { ph : Float
    , t : Float
    , start : Int
    , chunk : List Dot
    }


findStart : List Dot -> Start
findStart dots =
    let
        chunks =
            chunkDots dots

        initial =
            { score = 1.0e18
            , ph = 0
            , t = 0
            , start = 0
            , chunk = []
            }

        evalPh start chunk ph current =
            List.foldl
                (\t state ->
                    let
                        s =
                            searchScore ph t chunk
                    in
                    if s < state.score then
                        { state
                            | score = s
                            , ph = ph
                            , t = t
                            , start = start
                            , chunk = chunk
                        }

                    else
                        state
                )
                current
                ts

        evalChunk ( start, chunk ) current =
            List.foldl (\ph state -> evalPh start chunk ph state) current phs

        chosenStart =
            List.foldl evalChunk initial chunks
    in
    { ph = chosenStart.ph
    , t = chosenStart.t
    , start = chosenStart.start
    , chunk = chosenStart.chunk
    }


advance : Float -> Float -> Float -> List Dot -> Float
advance ph threshold t dots =
    List.foldl
        (\dot cur ->
            let
                ( _, _, e ) =
                    beatFor cur ph dot
            in
            if abs e < threshold then
                cur + 0.1 * e

            else
                cur
        )
        t
        dots


reverseAdvance : Float -> Float -> Float -> List Dot -> Float
reverseAdvance ph threshold t dots =
    List.foldl
        (\dot cur ->
            let
                ( _, _, e ) =
                    beatFor cur ph dot
            in
            if abs e < threshold then
                cur + 0.1 * e

            else
                cur
        )
        t
        (List.reverse dots)


finalPass : Float -> Float -> List Dot -> { placed : List Placed, ratio : Float }
finalPass ph tStart dots =
    let
        step dot ( t, placedRev, onCount ) =
            let
                ( _, k, e ) =
                    beatFor t ph dot

                onLine =
                    abs e < 25

                t2 =
                    if onLine then
                        t + 0.1 * e

                    else
                        t

                p =
                    { beat = k
                    , offset = t + e
                    , onLine = onLine
                    }
            in
            ( t2, p :: placedRev, onCount + (if onLine then 1 else 0) )

        ( _, rev, count ) =
            List.foldl step ( tStart, [], 0 ) dots

        total =
            List.length dots
    in
    { placed = List.reverse rev
    , ratio =
        if total == 0 then
            0

        else
            toFloat count / toFloat total
    }


place : List Dot -> { placed : List Placed, ratio : Float }
place dots =
    if List.isEmpty dots then
        { placed = [], ratio = 0 }

    else
        let
            startInfo =
                findStart dots

            tEnd =
                advance startInfo.ph 30 startInfo.t startInfo.chunk

            tHead =
                reverseAdvance startInfo.ph
                    30
                    tEnd
                    (List.take (startInfo.start + List.length startInfo.chunk) dots)
        in
        finalPass startInfo.ph tHead dots


convert : Array Row -> Maybe (Array Row)
convert rows =
    let
        dots =
            extractDots rows
    in
    if List.length dots < 300 then
        Nothing

    else
        let
            result =
                place dots
        in
        if result.ratio < 0.7 then
            Nothing

        else
            Just (buildRows result.placed)


buildRows : List Placed -> Array Row
buildRows placed =
    case List.head placed of
        Nothing ->
            Array.empty

        Just first ->
            let
                minBeat =
                    List.foldl (\p acc -> min p.beat acc) first.beat placed

                rawMaxBeat =
                    List.foldl (\p acc -> max (p.beat - minBeat) acc) 0 placed

                maxBeat =
                    min 2624 rawMaxBeat

                rowCount =
                    min 329 (maxBeat // 8 + 1)

                chosen =
                    chooseByBeat placed minBeat

                startOffset =
                    lineStart placed
            in
            Array.initialize rowCount (buildRow chosen startOffset)


chooseByBeat : List Placed -> Int -> Dict Int Placed
chooseByBeat placed minBeat =
    List.foldl
        (\p acc ->
            let
                rel =
                    p.beat - minBeat
            in
            case Dict.get rel acc of
                Nothing ->
                    Dict.insert rel { p | beat = rel } acc

                Just existing ->
                    if existing.onLine || not p.onLine then
                        acc

                    else
                        Dict.insert rel { p | beat = rel } acc
        )
        Dict.empty
        placed


lineStart : List Placed -> Float
lineStart placed =
    let
        offsets =
            placed
                |> List.filter .onLine
                |> List.take 9
                |> List.map .offset
                |> List.sort

        n =
            List.length offsets

        at i =
            List.drop i offsets |> List.head
    in
    if n == 0 then
        0

    else if modBy 2 n == 1 then
        Maybe.withDefault 0 (at (n // 2))

    else
        case ( at (n // 2 - 1), at (n // 2) ) of
            ( Just a, Just b ) ->
                (a + b) / 2

            _ ->
                0


buildRow : Dict Int Placed -> Float -> Int -> Row
buildRow chosen startOffset rowIndex =
    let
        beats =
            List.range (rowIndex * 8) (rowIndex * 8 + 7)
                |> List.filter (\beat -> beat < 2625)

        guideColumns beat =
            let
                frame =
                    if modBy 2 beat == 0 then
                        if modBy 4 beat == 0 then
                            [ 0, 192, 383 ]

                        else
                            [ 0, 383 ]

                    else
                        []

                horizontal =
                    if beat > 0 && modBy 140 beat == 0 then
                        List.map (\i -> 12 + i * 4) (List.range 0 90)

                    else
                        []
            in
            frame ++ horizontal

        dotColumns beat =
            case Dict.get beat chosen of
                Nothing ->
                    []

                Just p ->
                    let
                        col =
                            dotColumn startOffset p.offset
                    in
                    if col + 1 <= 383 then
                        [ col, col + 1 ]

                    else
                        [ col ]

        marks =
            List.concatMap
                (\beat ->
                    List.map (\col -> ( beat, col )) (guideColumns beat ++ dotColumns beat)
                )
                beats

        bytes =
            List.foldl
                (\( beat, col ) arr -> setColumnBit col (modBy 8 beat) arr)
                (Array.repeat 384 0)
                marks
    in
    Measurement.makeRow rowIndex (Array.toList bytes)


dotColumn : Float -> Float -> Int
dotColumn startOffset offset =
    let
        scaled =
            (offset - startOffset) * 7 / 8 + 180

        m =
            scaled - 360 * toFloat (floor (scaled / 360))
    in
    12 + floor m


setColumnBit : Int -> Int -> Array Int -> Array Int
setColumnBit col bit arr =
    if col < 0 || col >= 384 then
        arr

    else
        case Array.get col arr of
            Just byte ->
                Array.set col (Bitwise.or byte (Bitwise.shiftRightBy bit 0x80)) arr

            Nothing ->
                arr
