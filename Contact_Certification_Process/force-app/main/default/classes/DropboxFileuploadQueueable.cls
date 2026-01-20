public class DropboxFileuploadQueueable implements Queueable, Database.allowscallouts{
    
    public Map<String,Blob> PdfObjects;
    public Map<Id,Contact> ContactRecords;
    public string FolderPath='/certificates/';
    
    
    public String token;
    
    public DropboxFileuploadQueueable( Map<String,Blob> pdfObject, Map<Id,Contact> contactRecords){
        this.PdfObjects=pdfObject;
        this.ContactRecords=contactRecords; 
    }
    
    
    public class UploadSessions{
        public String sessionId;
        public String contactName;
        public blob pdfdata;
    }
    
    public void execute(QueueableContext context) {
    try {
        // Generating token
        token = getNewAccessToken();
        
        // Step 1: Creating session ids
        List<UploadSessions> allSessions = createSessions();
        
        if(allSessions.isEmpty()) return;
        
        // Process in small batches to avoid heap limits
        Integer BATCH_SIZE = 3; // Process 3 sessions at a time
        List<UploadSessions> successfulSessions = new List<UploadSessions>();
        
        for(Integer i = 0; i < allSessions.size(); i += BATCH_SIZE) {
            // Create a small batch
            List<UploadSessions> smallBatch = new List<UploadSessions>();
            for(Integer j = i; j < Math.min(i + BATCH_SIZE, allSessions.size()); j++) {
                smallBatch.add(allSessions[j]);
            }
            
            try {
                // Step 2: Fill sessions with PDFs (ONE HTTP call for this batch)
                fillSessionsWithPDFs(smallBatch);
                
                // Add to successful list
                successfulSessions.addAll(smallBatch);
                
                // Clear variables to free heap
                smallBatch.clear();
            } catch(Exception e) {
                ErrorHandler.logError('DropboxFileuploadQueueable', 'execute - fillSessions loop', 
                                    'Batch index: ' + i, null, e);
                System.debug('Error processing batch ' + i + ': ' + e.getMessage());
            }
        }
        
        if(!successfulSessions.isEmpty()) {
            // Step 3: Upload the PDFs (commit sessions)
            Map<String, String> fileIds = commitAndGetFileIds(successfulSessions); 
            
            if(!fileIds.isEmpty()) {
                // Step 4: Update contacts
                updateContacts(fileIds);
            }
        }
    } catch(Exception e) {
        ErrorHandler.logError('DropboxFileuploadQueueable', 'execute', 
                            'PdfObjects size: ' + (PdfObjects != null ? PdfObjects.size() : 0), 
                            null, e);
    }
}
    
    
    //Getting tolken from drop box
    public static String getNewAccessToken() {
        try {
            Dropbox_Settings__mdt settings = [SELECT API_Key__c, API_Secret__c, Refresh_Token__c 
                                              FROM Dropbox_settings__mdt 
                                              LIMIT 1];
            
            String appKey = settings.API_Key__c;
            String appSecret = settings.API_Secret__c;
            String refreshToken = settings.Refresh_Token__c;
            
            HttpRequest req = new HttpRequest();
            req.setEndpoint('https://api.dropbox.com/oauth2/token');
            req.setMethod('POST');
            req.setHeader('Content-Type', 'application/x-www-form-urlencoded');
            
            Blob headerValue = Blob.valueOf(appKey + ':' + appSecret);
            String authorizationHeader = 'Basic ' + EncodingUtil.base64Encode(headerValue);
            req.setHeader('Authorization', authorizationHeader);
            
            String requestBody = 'grant_type=refresh_token&refresh_token=' + refreshToken;
            req.setBody(requestBody);
            
            HttpResponse res = new Http().send(req);
            
            if(res.getStatusCode() != 200) {
                ErrorHandler.logError('DropboxFileuploadQueueable', 'getNewAccessToken', 
                                    requestBody, res.getBody(), null);
                throw new CalloutException('Failed to get access token: ' + res.getStatusCode());
            }
            
            System.debug('Access token generated.');
            Map<String, Object> responseMap = (Map<String, Object>)JSON.deserializeUntyped(res.getBody());
            return (String)responseMap.get('access_token');
        } catch(Exception e) {
            ErrorHandler.logError('DropboxFileuploadQueueable', 'getNewAccessToken', 
                                null, null, e);
            throw e;
        }
    }
    
    
    
    //method to create sessions
    public List<UploadSessions> createSessions(){
        
        list<UploadSessions> sessions=new List<UploadSessions>();
        
        System.debug('Creating '+PdfObjects.keyset().size()+' empty sessions.');
        
        HttpRequest req=new HttpRequest();
        req.setEndpoint('https://api.dropboxapi.com/2/files/upload_session/start_batch');
        //req.setEndpoint('https://api.dropboxapi.com/2/files/upload_session/start_batc');// For testing
        req.setMethod('POST');
        req.setHeader('Authorization', 'Bearer ' + token);
        req.setHeader('Content-Type', 'application/json');
        
        //Telling drop box i need X no of boxes
        req.setBody(JSON.serialize(new Map<String, Object>{
            'num_sessions' => PdfObjects.keyset().size(),
                'session_type' => new Map<String, Object>{ '.tag' => 'concurrent' }
        }));
        
        HttpResponse response= new Http().send(req);
        System.debug('step 1: create sessions response code='+response.getStatuscode());
        
        Map<String,Object> responseBody= (Map<String,Object>)JSON.DeserializeUntyped(response.getBody());
        List<String> sessionIdsList = new List<String>();
        for(Object obj : (List<Object>)responseBody.get('session_ids')) {
            sessionIdsList.add((String)obj);
        }
        
        Integer i=0;
        For(String conName:PdfObjects.keyset()){
            UploadSessions session=new UploadSessions();
            session.sessionId=sessionIdsList[i++];
            session.contactName=conName;
            session.pdfData=PdfObjects.get(conName);
            sessions.add(session);
        }
        return sessions;
    }
    
    //step 2: filling sessions in Dropbox with pdfs 
    public void fillSessionsWithPDFs(List<UploadSessions> sessions) {
    try {
        if(sessions.size() == 0) return;
        
        // 1. Prepare ALL entries
        List<Map<String, Object>> entries = new List<Map<String, Object>>();
        String combinedBase64 = '';
        
        for(UploadSessions session : sessions) {
            // Add entry for this session's chunk
            entries.add(new Map<String, Object>{
                'close' => true,
                'cursor' => new Map<String, Object>{
                    'offset' => 0,
                    'session_id' => session.sessionId
                },
                'length' => session.pdfData.size()
            });
            
            // Append this chunk's data
            combinedBase64 += EncodingUtil.base64Encode(session.pdfData);
        }
        
        // 2. Send ONE batch request with ALL data
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://content.dropboxapi.com/2/files/upload_session/append_batch');
        req.setMethod('POST');
        req.setHeader('Authorization', 'Bearer ' + token);
        req.setHeader('Content-Type', 'application/octet-stream');
        
        String apiArgs = JSON.serialize(new Map<String, Object>{'entries' => entries});
        req.setHeader('Dropbox-API-Arg', apiArgs);
        
        // Convert combined data once
        Blob requestBody = EncodingUtil.base64Decode(combinedBase64);
        req.setBodyAsBlob(requestBody);
        
        // 3. ONE HTTP call
        HttpResponse res = new Http().send(req);
        
        // Log if response is not successful
        if(res.getStatusCode() != 200) {
            ErrorHandler.logError('DropboxFileuploadQueueable', 'fillSessionsWithPDFs', 
                                apiArgs, res.getBody(), null);
        }
        
        System.debug('Batch response: ' + res.getStatusCode());
        System.debug('Response body: ' + res.getBody());
        
    } catch(Exception e) {
        ErrorHandler.logError('DropboxFileuploadQueueable', 'fillSessionsWithPDFs', 
                            null, null, e);
        throw e; // Re-throw to be caught by execute method
    }
}
    
    
    
    // step 3: move all boxes to final location
    private Map<String, String> commitAndGetFileIds(List<UploadSessions> sessions) { 
    try {
        System.debug('STEP 3: Committing all sessions and getting file IDs');
        List<Map<String, Object>> moveInstructions = new List<Map<String, Object>>();
        
        for(UploadSessions session : sessions) {
            moveInstructions.add(new Map<String, Object>{
                'cursor' => new Map<String, Object>{
                    'session_id' => session.sessionId,
                    'offset' => session.pdfData.size()
                },
                'commit' => new Map<String, Object>{
                    'path' => FolderPath + session.contactName,
                    'mode' => 'add',
                    'autorename' => false,  
                    'mute' => false,       
                    'strict_conflict' => false
                }
            });
        }
        
        // Single call to move ALL boxes
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://api.dropboxapi.com/2/files/upload_session/finish_batch_v2');
        req.setMethod('POST');
        req.setHeader('Authorization', 'Bearer ' + token);
        req.setHeader('Content-Type', 'application/json');
        
        String requestBody = JSON.serialize(new Map<String, Object>{'entries' => moveInstructions});
        req.setBody(requestBody);
        
        HttpResponse res = new Http().send(req);
        
        // Log error if not successful
        if(res.getStatusCode() != 200) {
            ErrorHandler.logError('DropboxFileuploadQueueable', 'commitAndGetFileIds', 
                                requestBody, res.getBody(), null);
        }
        
        System.debug('Step 3: response - ' + res.getBody());
        
        Map<String, String> fileIds = new Map<String, String>(); 
        
        if(res.getStatusCode() == 200) {
            Map<String, Object> response = (Map<String, Object>)JSON.deserializeUntyped(res.getBody());
            List<Object> results = (List<Object>)response.get('entries');
            
            for(Integer i = 0; i < results.size(); i++) {
                Map<String, Object> result = (Map<String, Object>)results[i];
                String tag = String.valueOf(result.get('.tag'));
                
                if(tag == 'success') {
                    String dropboxFileId = String.valueOf(result.get('id'));
                    String fileName = String.valueOf(result.get('name'));
                    fileIds.put(fileName, dropboxFileId);
                } else if(tag == 'failure') {
                    // Log individual failure
                    String errorDetails = JSON.serialize(result);
                    ErrorHandler.logError('DropboxFileuploadQueueable', 'commitAndGetFileIds - individual failure', 
                                        'Session: ' + sessions[i].sessionId, errorDetails, null);
                }
            }
        }
        
        return fileIds;
    } catch(Exception e) {
        ErrorHandler.logError('DropboxFileuploadQueueable', 'commitAndGetFileIds', 
                            null, null, e);
        return new Map<String, String>(); // Return empty map on error
    }
}
    
    //STEP 4: UPDATE CONTACTS WITH FILE IDs
    private void updateContacts(Map<String, String> fileIds) {
        try {
            System.debug('STEP 4: Updating ' + fileIds.size() + ' contacts.');
            
            if(fileIds.isEmpty()) return;
            
            List<Messaging.SingleEmailMessage> emails = new List<Messaging.SingleEmailMessage>();        
            List<Contact> toUpdate = new List<Contact>();
            
            for(String fileName : fileIds.keySet()) { 
                try {
                    Id contactId = Id.valueOf(fileName.removeEnd('.pdf').substringAfterLast('_'));
                    System.debug(contactId);
                    
                    toUpdate.add(new Contact(
                        Id = contactId,
                        DropBox_Id__c = fileIds.get(fileName), 
                        Status__c = 'Active'
                    ));
                    
                    Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
                    mail.setToAddresses(new String[]{ContactRecords.get(contactId).email});
                    mail.setSubject('Your Certificate is Ready');
                    
                    String documentUrl = 'https://www.dropbox.com/home/certificates?preview=' + 
                                         EncodingUtil.urlEncode(fileName, 'UTF-8');
                    
                    String emailBody = 'Hello ' + ContactRecords.get(contactId).Name + ',\n\n';
                    emailBody += 'Your certificate is ready.\n';
                    emailBody += 'Open it here:' + documentUrl + '\n\n';
                    mail.setPlainTextBody(emailBody);
                    emails.add(mail);
                } catch(Exception contactError) {
                    ErrorHandler.logError('DropboxFileuploadQueueable', 'updateContacts - loop', 
                                        'FileName: ' + fileName, null, contactError);
                }
            }
            
            if(!toUpdate.isEmpty()) {
                update toUpdate;
                System.debug('Successfully updated ' + toUpdate.size() + ' contacts');
            }
            
            if(!emails.isEmpty()) {
                try {
                    Messaging.sendEmail(emails);
                    System.debug('Sent ' + emails.size() + ' emails');
                } catch(Exception emailError) {
                    ErrorHandler.logError('DropboxFileuploadQueueable', 'updateContacts - sendEmail', 
                                        'Email count: ' + emails.size(), null, emailError);
                }
            }
        } catch(Exception e) {
            ErrorHandler.logError('DropboxFileuploadQueueable', 'updateContacts', 
                                'FileIds count: ' + fileIds.size(), null, e);
        }
    }
    
}