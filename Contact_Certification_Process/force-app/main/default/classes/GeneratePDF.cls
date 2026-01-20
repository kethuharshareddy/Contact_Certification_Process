public class GeneratePDF {
    
    public class contactCertificateInput{
        @invocableVariable
        public List<Contact> contacts;
        
        @Invocablevariable
        public Boolean generatePdfAndUpload;
        
    }
    
    
    public class outputWrapper{
        @invocablevariable
        public String result;
    }
    
    @Invocablemethod
    public static List<GeneratePDF.outputWrapper> processPdfMethod(List<contactCertificateInput> contactCertificateList){
        
        outputWrapper output=new outputWrapper();
        
        try{
            Map<String, Blob> pdfObjects=new Map<String, Blob>();
            Map<Id, Contact> ContactRecords=new Map<Id, Contact>();
            contactCertificateInput input=contactCertificateList[0];
            System.debug('In generate PDF class, input from flow: '+contactCertificateList[0]);
             
            List<Contact> contacts=[Select id, Account.Name,Email, Name from Contact where Id in :Input.Contacts];
            
            If(input.generatePdfAndUpload){
                For(Contact con:Contacts){
                    String fileName= con.Name+'_'+con.id+'.pdf';
                    String htmlContent = '<html><body>' +
                        '<h1>Membership Certificate</h1>' +
                        '<p>This certifies that <strong>' + con.Name + '</strong></p>' +
                        '<p>is a member of <strong>' + con.Account.Name + '</strong></p>' +
                        '<p>Email: ' +con.email+ '</p>' +
                        '<p>Issue Date: ' + Date.today().format() + '</p>' +
                        '<br/><p>Signature:</p>' +
                        '</body></html>';
                    
                    Blob pdfObj= Blob.toPDF(htmlContent);
                    pdfObjects.put(fileName,pdfObj);
                    ContactRecords.put(con.id,con);
                }
            }
            
            if(pdfObjects.size() > 0){
                System.debug('Queable class called.');System.enqueueJob(new DropboxFileuploadQueueable(pdfObjects,ContactRecords));
               output.result='Process completed!!! Click on Finish.';
                
            }
        }Catch(Exception ex){
            System.debug('Exception called');
            ErrorHandler.logError('GeneratePDF','processPdfMethod',null,null,ex );
        }
        
        return new List<GeneratePDF.outputWrapper>{output};
            }
    
}