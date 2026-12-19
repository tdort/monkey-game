// Comfort vignette: darkens the edges of each eye's view. Drawn on a quad just
// in front of the camera; works with single-pass instanced stereo on Quest.
Shader "MonkeyGame/Vignette"
{
    Properties
    {
        _Amount ("Amount", Range(0, 1)) = 0
    }
    SubShader
    {
        Tags { "Queue" = "Overlay" "RenderType" = "Transparent" "IgnoreProjector" = "True" }
        ZWrite Off ZTest Always Cull Off
        Blend SrcAlpha OneMinusSrcAlpha
        Pass
        {
            CGPROGRAM
            #pragma vertex vert
            #pragma fragment frag
            #pragma multi_compile_instancing
            #include "UnityCG.cginc"
            float _Amount;
            struct appdata
            {
                float4 vertex : POSITION;
                UNITY_VERTEX_INPUT_INSTANCE_ID
            };
            struct v2f
            {
                float4 pos : SV_POSITION;
                float4 screen : TEXCOORD0;
                UNITY_VERTEX_OUTPUT_STEREO
            };
            v2f vert (appdata v)
            {
                v2f o;
                UNITY_SETUP_INSTANCE_ID(v);
                UNITY_INITIALIZE_VERTEX_OUTPUT_STEREO(o);
                o.pos = UnityObjectToClipPos(v.vertex);
                o.screen = o.pos; // per-eye clip space
                return o;
            }
            fixed4 frag (v2f i) : SV_Target
            {
                UNITY_SETUP_STEREO_EYE_INDEX_POST_VERTEX(i);
                float2 ndc = i.screen.xy / i.screen.w;   // -1..1 across this eye's view
                float r = length(ndc);
                float edge = lerp(1.4, 0.35, _Amount);
                float a = smoothstep(edge - 0.35, edge, r) * saturate(_Amount * 1.4);
                return fixed4(0, 0, 0, a);
            }
            ENDCG
        }
    }
}
