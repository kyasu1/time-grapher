module SevenBeatTest exposing (suite)

import Array exposing (Array)
import Bitwise
import Dict
import Expect
import Geometry
import Measurement
import OmegaDots
import SevenBeat exposing (Dot, Placed)
import Test exposing (Test)
import Types exposing (Row)


suite : Test
suite =
    Test.describe "SevenBeat"
        [ Test.describe "place" placeTests
        , Test.describe "extractDots" extractDotsTests
        , Test.describe "convert" convertTests
        ]


wrap360 : Float -> Float
wrap360 x =
    x - 360 * toFloat (floor (x / 360))


syntheticDots : Float -> Float -> Float -> Bool -> List Dot
syntheticDots f r swing noise =
    let
        p =
            5760 / f * (1 - r / 86400)
    in
    List.range 0 2999
        |> List.map
            (\n ->
                let
                    k =
                        floor ((toFloat n * 720 + 400 - 100) / p)

                    swingAdd =
                        if modBy 2 k == 1 then
                            swing

                        else
                            0

                    clean =
                        wrap360 (100 + toFloat k * p + swingAdd)

                    c =
                        if noise && modBy 5 n == 0 then
                            toFloat (modBy 360 (n * 137))

                        else
                            clean
                in
                { slot = n, column = c }
            )


omegaDots : List Dot
omegaDots =
    String.split "," OmegaDots.doubledColumns
        |> List.indexedMap
            (\n s ->
                if s == "-" then
                    Nothing

                else
                    String.toFloat s
                        |> Maybe.map (\v -> { slot = n, column = v / 2 })
            )
        |> List.filterMap identity


randomDots : List Dot
randomDots =
    List.range 0 2999
        |> List.foldl
            (\n ( x, acc ) ->
                let
                    x2 =
                        modBy 65536 (x * 1103 + 12345)
                in
                ( x2, { slot = n, column = toFloat (modBy 360 x2) } :: acc )
            )
            ( 1, [] )
        |> Tuple.second
        |> List.reverse


rateFromPlaced : List Placed -> Float
rateFromPlaced placed =
    let
        onLine =
            List.filter .onLine placed

        firstPerBeat =
            List.foldl
                (\p acc ->
                    if Dict.member p.beat acc then
                        acc

                    else
                        Dict.insert p.beat p acc
                )
                Dict.empty
                onLine
                |> Dict.values

        n =
            toFloat (List.length firstPerBeat)

        meanBeat =
            List.sum (List.map (\p -> toFloat p.beat) firstPerBeat) / n

        meanOffset =
            List.sum (List.map .offset firstPerBeat) / n

        numerator =
            List.sum (List.map (\p -> (toFloat p.beat - meanBeat) * (p.offset - meanOffset)) firstPerBeat)

        denominator =
            List.sum (List.map (\p -> let dx = toFloat p.beat - meanBeat in dx * dx) firstPerBeat)

        slope =
            if denominator == 0 then
                0

            else
                numerator / denominator
    in
    -slope / (720 * 8 / 7) * 86400


placeTests : List Test
placeTests =
    let
        check name dots expectedRatio expectedRate =
            Test.test name <|
                \_ ->
                    let
                        result =
                            SevenBeat.place dots
                    in
                    Expect.all
                        [ \_ -> Expect.atLeast expectedRatio result.ratio
                        , \_ -> Expect.within (Expect.Absolute 0.2) expectedRate (rateFromPlaced result.placed)
                        ]
                        ()
    in
    [ check "F=7 r=0" (syntheticDots 7 0 0 False) 0.95 0
    , check "F=7 r=5" (syntheticDots 7 5 0 False) 0.95 5
    , check "F=7 r=-60" (syntheticDots 7 -60 0 False) 0.95 -60
    , check "F=7 r=100" (syntheticDots 7 100 0 False) 0.95 100
    , check "F=7 r=5 片振り10" (syntheticDots 7 5 10 False) 0.95 5
    , check "F=7 r=10 雑音20%" (syntheticDots 7 10 0 True) 0.7 10
    , check "オメガ8800実データ" omegaDots 0.95 -5.4
    , Test.test "F=8 r=0 は比率が低い" <| \_ ->
        Expect.lessThan 0.7 (SevenBeat.place (syntheticDots 8 0 0 False)).ratio
    , Test.test "F=8 r=-30 は比率が低い" <| \_ ->
        Expect.lessThan 0.7 (SevenBeat.place (syntheticDots 8 -30 0 False)).ratio
    , Test.test "でたらめな点は比率が低い" <| \_ ->
        Expect.lessThan 0.7 (SevenBeat.place randomDots).ratio
    ]


setBit : Int -> Int -> Array Int -> Array Int
setBit col bit arr =
    case Array.get col arr of
        Just byte ->
            Array.set col (Bitwise.or byte (Bitwise.shiftRightBy bit 0x80)) arr

        Nothing ->
            arr


rowsFromMarks : Int -> List ( Int, Int ) -> Array Row
rowsFromMarks slotCount marks =
    let
        rowCount =
            (slotCount + 7) // 8

        markRow i =
            List.foldl
                (\( beat, col ) arr ->
                    if beat // 8 == i then
                        setBit col (modBy 8 beat) arr

                    else
                        arr
                )
                (Array.repeat 384 0)
                marks
                |> Array.toList
    in
    Array.initialize rowCount (\i -> Measurement.makeRow i (markRow i))


rowsFromDots : List Dot -> Array Row
rowsFromDots dots =
    let
        maxSlot =
            List.foldl (\d acc -> max d.slot acc) 0 dots
    in
    rowsFromMarks (maxSlot + 1) (List.map (\d -> ( d.slot, 12 + round d.column )) dots)


bitAt : Row -> Int -> Int -> Bool
bitAt row beat col =
    case Array.get col (Array.fromList row.bytes) of
        Just byte ->
            Geometry.bitSet byte (modBy 8 beat)

        Nothing ->
            False


extractDotsTests : List Test
extractDotsTests =
    [ Test.test "枠線と中心線だけの枠は点なし" <| \_ ->
        let
            rows =
                rowsFromMarks 8 [ ( 4, 0 ), ( 4, 383 ), ( 4, 192 ) ]
        in
        Expect.equal [] (SevenBeat.extractDots rows)
    , Test.test "連続する2点は中央から12引いた1点になる" <| \_ ->
        let
            rows =
                rowsFromMarks 8 [ ( 5, 192 ), ( 5, 193 ) ]
        in
        Expect.equal [ { slot = 5, column = 180.5 } ] (SevenBeat.extractDots rows)
    , Test.test "横線と打点が同じ枠にあっても横線を除く" <| \_ ->
        let
            horizontal =
                List.map (\i -> ( 8, 12 + i * 4 )) (List.range 0 90)

            rows =
                rowsFromMarks 16 (horizontal ++ [ ( 8, 201 ), ( 8, 202 ) ])
        in
        Expect.equal [ { slot = 8, column = 189.5 } ] (SevenBeat.extractDots rows)
    ]


convertTests : List Test
convertTests =
    let
        sevenZero =
            rowsFromDots (syntheticDots 7 0 0 False)

        converted =
            SevenBeat.convert sevenZero
    in
    [ Test.test "空の配列は変換しない" <| \_ ->
        Expect.equal Nothing (SevenBeat.convert Array.empty)
    , Test.test "299点の7振動は変換しない" <| \_ ->
        let
            dots =
                syntheticDots 7 0 0 False |> List.take 299
        in
        Expect.equal Nothing (SevenBeat.convert (rowsFromDots dots))
    , Test.test "3000点の8振動は変換しない" <| \_ ->
        Expect.equal Nothing (SevenBeat.convert (rowsFromDots (syntheticDots 8 0 0 False)))
    , Test.test "3000枠の7振動は328または329行の連番になる" <| \_ ->
        case converted of
            Nothing ->
                Expect.fail "変換されなかった"

            Just rows ->
                let
                    len =
                        Array.length rows

                    indices =
                        Array.toList rows |> List.map .index
                in
                Expect.all
                    [ \_ -> Expect.equal True (len == 328 || len == 329)
                    , \_ -> Expect.equal (List.range 0 (len - 1)) indices
                    ]
                    ()
    , Test.test "beat 140 の行に横線の点がすべて立つ" <| \_ ->
        case converted of
            Nothing ->
                Expect.fail "変換されなかった"

            Just rows ->
                case Array.get 17 rows of
                    Nothing ->
                        Expect.fail "17行目がない"

                    Just row ->
                        let
                            columns =
                                List.map (\i -> 12 + i * 4) (List.range 0 90)
                        in
                        Expect.equal (List.repeat 91 True)
                            (List.map (\col -> bitAt row 140 col) columns)
    , Test.test "罫線は7振動で描き直される" <| \_ ->
        case converted of
            Nothing ->
                Expect.fail "変換されなかった"

            Just rows ->
                let
                    maxBeat =
                        min 2624 (Array.length rows * 8 - 1)

                    beats =
                        List.range 0 maxBeat

                    checkRow beat =
                        case Array.get (beat // 8) rows of
                            Nothing ->
                                False

                            Just row ->
                                let
                                    even =
                                        modBy 2 beat == 0

                                    four =
                                        modBy 4 beat == 0
                                in
                                (bitAt row beat 0 == even)
                                    && (bitAt row beat 383 == even)
                                    && (if four then bitAt row beat 192 else True)
                in
                Expect.equal (List.repeat (maxBeat + 1) True) (List.map checkRow beats)
    , Test.test "2625拍目以降は点も罫線も描かず、329行を超えない" <| \_ ->
        case converted of
            Nothing ->
                Expect.fail "変換されなかった"

            Just rows ->
                let
                    len =
                        Array.length rows

                    lastRow =
                        Array.get 328 rows

                    anyMark row beat =
                        List.any (\col -> bitAt row beat col) (List.range 0 383)
                in
                case lastRow of
                    Nothing ->
                        Expect.fail "329行目がない"

                    Just row ->
                        Expect.all
                            [ \_ -> Expect.atMost 329 len
                            , \_ -> Expect.equal 329 len
                            , \_ -> Expect.equal True (anyMark row 2624)
                            , \_ ->
                                Expect.equal (List.repeat 7 False)
                                    (List.map (anyMark row) (List.range 2625 2631))
                            ]
                            ()
    , Test.test "オメガ8800実データの変換後の線は中央から始まり、端の手前で終わる" <| \_ ->
        case SevenBeat.convert (rowsFromDots omegaDots) of
            Nothing ->
                Expect.fail "変換されなかった"

            Just rows ->
                let
                    dots =
                        SevenBeat.extractDots rows
                in
                case ( List.head dots, List.reverse dots |> List.head ) of
                    ( Just first, Just last ) ->
                        Expect.all
                            [ \_ -> Expect.within (Expect.Absolute 4) 192 (first.column + 12)
                            , \_ -> Expect.within (Expect.Absolute 6) 309 (last.column + 12)
                            , \_ -> Expect.lessThan 372 (last.column + 12)
                            ]
                            ()

                    _ ->
                        Expect.fail "変換後の点がない"
    , Test.test "オメガ8800実データの終端を終端目盛りで読むと -5.4 ± 0.4 秒/日" <| \_ ->
        case SevenBeat.convert (rowsFromDots omegaDots) of
            Nothing ->
                Expect.fail "変換されなかった"

            Just rows ->
                let
                    dots =
                        SevenBeat.extractDots rows
                in
                case List.reverse dots |> List.head of
                    Nothing ->
                        Expect.fail "変換後の点がない"

                    Just last ->
                        let
                            column =
                                last.column + 12

                            readRate =
                                -120 * (column - 192) / 2625
                        in
                        Expect.within (Expect.Absolute 0.4) -5.4 readRate
    , Test.test "±60秒/日の7振動は、線が最初に端へ届くのが360拍前後になる" <| \_ ->
        let
            edgeBeat rate =
                case SevenBeat.convert (rowsFromDots (syntheticDots 7 rate 0 False)) of
                    Nothing ->
                        Nothing

                    Just rows ->
                        SevenBeat.extractDots rows
                            |> List.filter
                                (\d ->
                                    let
                                        col =
                                            d.column + 12
                                    in
                                    col <= 13 || col >= 371
                                )
                            |> List.head
                            |> Maybe.map .slot
        in
        case ( edgeBeat 60, edgeBeat -60 ) of
            ( Just plus, Just minus ) ->
                Expect.all
                    [ \_ -> Expect.within (Expect.Absolute 12) 360 (toFloat plus)
                    , \_ -> Expect.within (Expect.Absolute 12) 360 (toFloat minus)
                    ]
                    ()

            _ ->
                Expect.fail "端へ届く拍が見つからない"
    ]
