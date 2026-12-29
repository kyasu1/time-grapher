module TextFit exposing (estimateTextWidth, fitFontSize)


estimateTextWidth : Float -> String -> Float
estimateTextWidth fontSize text =
    text
        |> String.toList
        |> List.map (charWidth fontSize)
        |> List.sum


fitFontSize : Float -> Float -> String -> Float
fitFontSize baseFont available text =
    let
        width =
            estimateTextWidth baseFont text
    in
    if width <= 0 || width <= available then
        baseFont

    else
        baseFont * max 0 available / width


charWidth : Float -> Char -> Float
charWidth fontSize c =
    if Char.toCode c > 126 then
        fontSize

    else
        fontSize * asciiWidth (Char.toCode c)


asciiWidth : Int -> Float
asciiWidth code =
    if code == 32 then
        0.34

    else if code >= 48 && code <= 57 then
        0.67

    else if code >= 65 && code <= 90 then
        if code == 87 then
            1.01

        else if code == 77 then
            0.95

        else
            0.8

    else if code >= 97 && code <= 122 then
        if code == 109 then
            0.94

        else if code == 119 then
            0.78

        else
            0.66

    else
        case code of
            33 ->
                0.32

            34 ->
                0.36

            35 ->
                0.67

            36 ->
                0.66

            37 ->
                0.89

            38 ->
                0.8

            39 ->
                0.2

            40 ->
                0.36

            41 ->
                0.36

            42 ->
                0.4

            43 ->
                0.67

            44 ->
                0.29

            45 ->
                0.37

            46 ->
                0.29

            47 ->
                0.48

            58 ->
                0.29

            59 ->
                0.29

            60 ->
                0.59

            61 ->
                0.67

            62 ->
                0.59

            63 ->
                0.58

            64 ->
                1.02

            91 ->
                0.36

            92 ->
                0.48

            93 ->
                0.36

            94 ->
                0.54

            95 ->
                0.56

            96 ->
                0.51

            123 ->
                0.36

            124 ->
                0.38

            125 ->
                0.36

            126 ->
                0.59

            _ ->
                0.68
