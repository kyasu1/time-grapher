module GridPreview exposing
    ( PreviewParts
    , detectSeparatorRow
    , intervalFromSeparatorIndices
    , previewParts
    , previewStartBeat
    , separatorPreviewRows
    )

import Array
import Types exposing (Measurement, Phase(..))


type alias PreviewParts =
    { frameLeft : String
    , frameRight : String
    , center : String
    , separators : String
    }


separatorColumns : List Int
separatorColumns =
    List.map (\i -> 12 + i * 4) (List.range 0 90)


detectSeparatorRow : List Int -> Bool
detectSeparatorRow bytes =
    let
        array =
            Array.fromList bytes

        count =
            separatorColumns
                |> List.filter
                    (\col ->
                        Array.get col array
                            |> Maybe.map (\byte -> modBy 2 byte == 1)
                            |> Maybe.withDefault False
                    )
                |> List.length
    in
    count >= 64


intervalFromSeparatorIndices : List Int -> Maybe Int
intervalFromSeparatorIndices indices =
    case List.reverse indices of
        [] ->
            Nothing

        [ latest ] ->
            let
                interval =
                    latest + 1
            in
            if interval >= 1 then
                Just interval

            else
                Nothing

        latest :: previous :: _ ->
            let
                interval =
                    latest - previous
            in
            if interval >= 1 then
                Just interval

            else
                Nothing


previewStartBeat : Measurement -> Maybe Int
previewStartBeat m =
    case m.phase of
        Armed ->
            if Array.isEmpty m.rows then
                Just 0

            else
                Nothing

        Measuring ->
            Just (Array.length m.rows * 8)

        _ ->
            Nothing


separatorPreviewRows : Measurement -> List Int
separatorPreviewRows m =
    case previewStartBeat m of
        Nothing ->
            []

        Just _ ->
            let
                rowList =
                    Array.toList m.rows

                received =
                    List.length rowList

                separatorIndices =
                    List.filterMap
                        (\row ->
                            if row.separator then
                                Just row.index

                            else
                                Nothing
                        )
                        rowList
            in
            case ( intervalFromSeparatorIndices separatorIndices, List.reverse separatorIndices |> List.head ) of
                ( Just interval, Just lastSeparator ) ->
                    let
                        generate k acc =
                            if k > 374 then
                                List.reverse acc

                            else
                                generate (k + interval)
                                    (if k >= received then
                                        k :: acc

                                     else
                                        acc
                                    )
                    in
                    generate (lastSeparator + interval) []

                _ ->
                    []


previewParts : Measurement -> Maybe PreviewParts
previewParts m =
    case previewStartBeat m of
        Nothing ->
            Nothing

        Just startBeat ->
            let
                frameBeats =
                    beatsFromTo startBeat 2998 2

                centerBeats =
                    beatsFromTo startBeat 2996 4

                separatorRows =
                    separatorPreviewRows m
            in
            Just
                { frameLeft = dotsAtColumns frameBeats [ 0 ]
                , frameRight = dotsAtColumns frameBeats [ 383 ]
                , center = dotsAtColumns centerBeats [ 192 ]
                , separators =
                    String.concat
                        (List.map
                            (\rowIndex ->
                                dotsAtBeat (rowIndex * 8 + 7) separatorColumns
                            )
                            separatorRows
                        )
                }


beatsFromTo : Int -> Int -> Int -> List Int
beatsFromTo start end step =
    if start > end then
        []

    else
        List.range 0 ((end - start) // step)
            |> List.map (\i -> start + i * step)


dotsAtColumns : List Int -> List Int -> String
dotsAtColumns beats columns =
    String.concat
        (List.concatMap
            (\beat ->
                List.map (\col -> dot col beat) columns
            )
            beats
        )


dotsAtBeat : Int -> List Int -> String
dotsAtBeat beat columns =
    String.concat (List.map (\col -> dot col beat) columns)


dot : Int -> Int -> String
dot col beat =
    "M" ++ String.fromInt col ++ " " ++ String.fromInt beat ++ "h1v1h-1z"
