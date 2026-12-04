#tag Module
Protected Module RoonAPIImages
	#tag Method, Flags = &h0
		Function GetAlbumArt(api As RoonAPI, zone As Dictionary, scale As String = "fit", width As Integer = 300, height As Integer = 300) As Picture
		  ' Récupère la pochette d'album de ce qui joue actuellement
		  If Not zone.HasKey("now_playing") Then Return Nil
		  
		  Dim nowPlaying As Dictionary = zone.Value("now_playing")
		  If Not nowPlaying.HasKey("image_key") Then Return Nil
		  
		  Dim imageKey As String = nowPlaying.Value("image_key").StringValue
		  Return GetImage(api, imageKey, scale, width, height)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GetImage(api As RoonAPI, imageKey As String, scale As String = "fit", width As Integer = 500, height As Integer = 500) As Picture
		  ' Récupère une image (pochette d'album, etc.)
		  If api.Socket = Nil Or api.Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return Nil
		  If imageKey = "" Then Return Nil
		  
		  Dim opts As New Dictionary
		  opts.Value("image_key") = imageKey
		  opts.Value("scale") = scale  ' "fit", "fill", "stretch"
		  opts.Value("width") = width
		  opts.Value("height") = height
		  opts.Value("format") = "image/jpeg"  ' ou "image/png"
		  
		  Dim requestId As Integer = api.Socket.SendRequest(RoonAPIModule.kServiceImage, "get_image", opts)
		  
		  ' Dans une vraie implémentation, il faudrait un système de callbacks asynchrones
		  ' pour recevoir les données binaires de l'image
		  
		  Return Nil
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GetImageKeyFromZone(zone As Dictionary) As String
		  ' Extrait la clé d'image de ce qui joue dans une zone
		  If Not zone.HasKey("now_playing") Then Return ""
		  
		  Dim nowPlaying As Dictionary = zone.Value("now_playing")
		  If Not nowPlaying.HasKey("image_key") Then Return ""
		  
		  Return nowPlaying.Value("image_key").StringValue
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GetImageUrl(api As RoonAPI, imageKey As String, scale As String = "fit", width As Integer = 500, height As Integer = 500) As String
		  ' Construit l'URL pour accéder à une image via HTTP
		  If imageKey = "" Or api.Host = "" Then Return ""
		  
		  Dim url As String = "http://" + api.Host + ":" + Str(api.Port) + "/api/image"
		  url = url + "?image_key=" + EncodeURLComponent(imageKey)
		  url = url + "&scale=" + scale
		  url = url + "&width=" + Str(width)
		  url = url + "&height=" + Str(height)
		  url = url + "&format=image/jpeg"
		  
		  Return url
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function HasImage(nowPlaying As Dictionary) As Boolean
		  ' Vérifie si des données now_playing contiennent une image
		  If nowPlaying = Nil Then Return False
		  Return nowPlaying.HasKey("image_key") And nowPlaying.Value("image_key").StringValue <> ""
		End Function
	#tag EndMethod


	#tag ViewBehavior
		#tag ViewProperty
			Name="Name"
			Visible=true
			Group="ID"
			InitialValue=""
			Type="String"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Index"
			Visible=true
			Group="ID"
			InitialValue="-2147483648"
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Super"
			Visible=true
			Group="ID"
			InitialValue=""
			Type="String"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Left"
			Visible=true
			Group="Position"
			InitialValue="0"
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Top"
			Visible=true
			Group="Position"
			InitialValue="0"
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
	#tag EndViewBehavior
End Module
#tag EndModule
