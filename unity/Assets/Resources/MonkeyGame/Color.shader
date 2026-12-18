// Plain coloured surface with optional glow, for hands, gorillas, keys and crystals.
Shader "MonkeyGame/Color"
{
    Properties
    {
        _Color ("Color", Color) = (1, 1, 1, 1)
        _Emission ("Emission", Color) = (0, 0, 0, 0)
    }
    SubShader
    {
        Tags { "RenderType" = "Opaque" }
        LOD 100
        CGPROGRAM
        #pragma surface surf Lambert noforwardadd
        #pragma target 3.0
        fixed4 _Color;
        fixed4 _Emission;
        struct Input { float3 worldPos; };
        void surf (Input IN, inout SurfaceOutput o)
        {
            o.Albedo = _Color.rgb;
            o.Emission = _Emission.rgb;
            o.Alpha = 1;
        }
        ENDCG
    }
    FallBack "Diffuse"
}
