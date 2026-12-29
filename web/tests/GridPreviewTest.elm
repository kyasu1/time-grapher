module GridPreviewTest exposing (suite)

import Array
import Expect
import Geometry
import GridPreview
import Measurement
import Test exposing (Test)
import Types exposing (EndReason(..), Event(..), Measurement, Phase(..), Row)


emptyParts : GridPreview.PreviewParts
emptyParts =
    { frameLeft = ""
    , frameRight = ""
    , center = ""
    , separators = ""
    }


partsOf : Measurement -> GridPreview.PreviewParts
partsOf m =
    Maybe.withDefault emptyParts (GridPreview.previewParts m)


setColumn : Int -> Int -> List Int -> List Int
setColumn col value bytes =
    List.indexedMap
        (\i b ->
            if i == col then
                value

            else
                b
        )
        bytes


separatorRowBytes : Int -> List Int
separatorRowBytes count =
    List.foldl
        (\i bytes -> setColumn (12 + i * 4) 0x01 bytes)
        (List.repeat 384 0)
        (List.range 0 (count - 1))


row : Int -> Bool -> Row
row index separator =
    { index = index
    , path = ""
    , separator = separator
    , bytes = []
    }


measurement : Phase -> List Row -> Measurement
measurement phase rows =
    { phase = phase
    , rows = Array.fromList rows
    , condition = ""
    , warnings = []
    , beats = 3000
    }


rowsWithSeparators : Int -> List Int -> List Row
rowsWithSeparators count separatorIndices =
    List.range 0 (count - 1)
        |> List.map (\i -> row i (List.member i separatorIndices))


dotCount : String -> Int
dotCount path =
    (String.split "M" path |> List.length) - 1


hasDot : Int -> Int -> String -> Bool
hasDot col beat path =
    String.contains ("M" ++ String.fromInt col ++ " " ++ String.fromInt beat ++ "h1v1h-1z") path


expectedSeparatorRows : Int -> Int -> List Int
expectedSeparatorRows start interval =
    List.range 0 ((374 - start) // interval)
        |> List.map (\i -> start + i * interval)


suite : Test
suite =
    Test.describe "GridPreview"
        [ Test.test "区切り線は91点のうち最後の打点が64点以上あれば区切り線とみなす" <|
            \_ ->
                let
                    wrongBit =
                        List.foldl
                            (\i bytes -> setColumn (12 + i * 4) 0x02 bytes)
                            (List.repeat 384 0)
                            (List.range 0 90)

                    m64 =
                        Measurement.arm Measurement.initial
                            |> Measurement.applyEvent (RowReceived (separatorRowBytes 64))

                    mNormal =
                        Measurement.arm Measurement.initial
                            |> Measurement.applyEvent (RowReceived (List.repeat 384 0))
                in
                Expect.equal
                    [ True, False, False, True, False ]
                    [ GridPreview.detectSeparatorRow (separatorRowBytes 64)
                    , GridPreview.detectSeparatorRow (separatorRowBytes 63)
                    , GridPreview.detectSeparatorRow wrongBit
                    , Array.toList m64.rows |> List.head |> Maybe.map .separator |> Maybe.withDefault False
                    , Array.toList mNormal.rows |> List.head |> Maybe.map .separator |> Maybe.withDefault False
                    ]
        , Test.test "区切り線の間隔は1本目が行番号+1、2本目以降が直近2本の差、不正なら出さない" <|
            \_ ->
                Expect.equal
                    [ Nothing
                    , Just 13
                    , Just 12
                    , Just 13
                    , Just 13
                    , Nothing
                    , Nothing
                    ]
                    [ GridPreview.intervalFromSeparatorIndices []
                    , GridPreview.intervalFromSeparatorIndices [ 12 ]
                    , GridPreview.intervalFromSeparatorIndices [ 11 ]
                    , GridPreview.intervalFromSeparatorIndices [ 11, 24 ]
                    , GridPreview.intervalFromSeparatorIndices [ 11, 24, 37 ]
                    , GridPreview.intervalFromSeparatorIndices [ 5, 5 ]
                    , GridPreview.intervalFromSeparatorIndices [ 5, 4 ]
                    ]
        , Test.test "待機中は長い3本だけが3000打点まで出る" <|
            \_ ->
                let
                    m =
                        measurement Armed []

                    parts =
                        partsOf m
                in
                Expect.all
                    [ \_ ->
                        Expect.equal ( True, Just 0 )
                            ( GridPreview.previewParts m /= Nothing, GridPreview.previewStartBeat m )
                    , \_ ->
                        Expect.equal [ 1500, 1500, 750, 0 ]
                            [ dotCount parts.frameLeft, dotCount parts.frameRight, dotCount parts.center, dotCount parts.separators ]
                    , \_ ->
                        Expect.equal [ True, True, True, True ]
                            [ hasDot 0 0 parts.frameLeft
                            , hasDot 0 2998 parts.frameLeft
                            , hasDot 383 2998 parts.frameRight
                            , hasDot 192 2996 parts.center
                            ]
                    , \_ ->
                        Expect.equal [ False, False, False, True ]
                            [ hasDot 0 3000 parts.frameLeft
                            , hasDot 192 2999 parts.center
                            , GridPreview.separatorPreviewRows m /= []
                            , String.isEmpty parts.separators
                            ]
                    ]
                    ()
        , Test.test "Idle・終了・前のグラフを見せる待機中は下書きを出さない" <|
            \_ ->
                Expect.equal
                    [ Nothing, Nothing, Nothing, Nothing ]
                    [ GridPreview.previewParts (measurement Idle [])
                    , GridPreview.previewParts (measurement (Ended StoppedEarly) [ row 0 False ])
                    , GridPreview.previewParts (measurement Armed [ row 0 False ])
                    , GridPreview.previewParts (measurement (Ended Completed) [])
                    ]
        , Test.test "測定中は受信済みの行より後の範囲だけに下書きを出す" <|
            \_ ->
                let
                    m =
                        measurement Measuring (rowsWithSeparators 2 [])

                    parts =
                        partsOf m
                in
                Expect.equal
                    ( Just 16
                    , ( 1492, 746, 0 )
                    , ( True, True, False )
                    )
                    ( GridPreview.previewStartBeat m
                    , ( dotCount parts.frameLeft, dotCount parts.center, dotCount parts.separators )
                    , ( hasDot 0 16 parts.frameLeft
                      , hasDot 192 16 parts.center
                      , hasDot 0 14 parts.frameLeft
                      )
                    )
        , Test.test "最初の区切り線を受けると13行ごとに区切り線の下書きを出す" <|
            \_ ->
                let
                    m =
                        measurement Measuring (rowsWithSeparators 13 [ 12 ])

                    parts =
                        partsOf m

                    expected =
                        expectedSeparatorRows 25 13
                in
                Expect.equal
                    ( expected, 27, 27 * 91 )
                    ( GridPreview.separatorPreviewRows m
                    , List.length expected
                    , dotCount parts.separators
                    )
        , Test.test "先頭行が欠けた記録は最初12行間隔になり、2本目の受信で13行に直る" <|
            \_ ->
                let
                    first =
                        measurement Measuring (rowsWithSeparators 12 [ 11 ])

                    second =
                        measurement Measuring (rowsWithSeparators 25 [ 11, 24 ])

                    firstParts =
                        partsOf first

                    secondParts =
                        partsOf second
                in
                Expect.all
                    [ \_ ->
                        Expect.equal ( expectedSeparatorRows 23 12, expectedSeparatorRows 37 13 )
                            ( GridPreview.separatorPreviewRows first
                            , GridPreview.separatorPreviewRows second
                            )
                    , \_ ->
                        Expect.equal ( True, False )
                            ( hasDot 12 191 firstParts.separators
                            , hasDot 12 287 secondParts.separators
                            )
                    ]
                    ()
        , Test.test "13行以外の20行間隔でも受信した線から間隔を決める" <|
            \_ ->
                let
                    first =
                        measurement Measuring (rowsWithSeparators 20 [ 19 ])

                    second =
                        measurement Measuring (rowsWithSeparators 40 [ 19, 39 ])

                    firstParts =
                        partsOf first
                in
                Expect.all
                    [ \_ ->
                        Expect.equal
                            ( [ 39, 59, 79 ], expectedSeparatorRows 39 20, expectedSeparatorRows 59 20 )
                            ( List.take 3 (GridPreview.separatorPreviewRows first)
                            , GridPreview.separatorPreviewRows first
                            , GridPreview.separatorPreviewRows second
                            )
                    , \_ -> Expect.equal True (hasDot 12 319 firstParts.separators)
                    ]
                    ()
        , Test.test "受信済みの範囲にある予測区切り線は下書きに出さない" <|
            \_ ->
                let
                    m =
                        measurement Measuring (rowsWithSeparators 30 [ 12 ])

                    parts =
                        partsOf m
                in
                Expect.equal
                    True
                    ( (List.take 2 (GridPreview.separatorPreviewRows m) == [ 38, 51 ])
                        && not (hasDot 12 207 parts.separators)
                        && hasDot 12 311 parts.separators
                    )
        , Test.test "区切り線の下書きは同じ行の受信データと同じ位置・形になる" <|
            \_ ->
                let
                    m =
                        measurement Measuring (rowsWithSeparators 13 [ 12 ])

                    parts =
                        partsOf m

                    expectedRow25 =
                        Geometry.rowPath 25 (separatorRowBytes 91)

                    expectedRow12 =
                        Geometry.rowPath 12 (separatorRowBytes 91)
                in
                Expect.equal ( True, False )
                    ( String.contains expectedRow25 parts.separators
                    , String.contains expectedRow12 parts.separators
                    )
        ]
